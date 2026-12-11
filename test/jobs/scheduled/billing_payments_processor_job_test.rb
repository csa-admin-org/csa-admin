# frozen_string_literal: true

require "test_helper"
require "minitest/mock"

class Scheduled::BillingPaymentsProcessorJobTest < ActiveJob::TestCase
  test "retries HTTP timeouts every 20 minutes then discards" do
    attempts = 0
    import = ->(**) {
      attempts += 1
      raise Net::ReadTimeout
    }

    travel_to Time.zone.local(2026, 7, 27, 4) do
      Billing::PaymentsProcessor.stub(:retrieve_and_process!, import) do
        Scheduled::BillingPaymentsProcessorJob.perform_later
        perform_enqueued_jobs

        retry_delay = enqueued_jobs.sole.fetch(:at) - Time.current.to_f
        assert_operator retry_delay, :>=, 20.minutes.to_i
        assert_operator retry_delay, :<=, 23.minutes.to_i

        4.times { perform_enqueued_jobs }
      end
    end

    assert_equal 5, attempts
    assert_no_enqueued_jobs
  end

  test "retries a transient EBICS failure for the same tenant in one hour, then succeeds" do
    connection = ebics_connection
    client = ScriptedDownload.new([
      invalid_response_error,
      []
    ])
    reporter = ErrorRecorder.new

    with_rails_error(reporter) do
      with_ebics_download(client) do
        travel_to Time.zone.local(2026, 7, 27, 4) do
          Scheduled::BillingPaymentsProcessorJob.perform_later
          perform_enqueued_jobs

          assert_equal "healthy", connection.reload.health_status
          assert_nil connection.last_error_class
          assert_empty reporter.reports
          assert_hourly_retry(attempt: 1)

          perform_enqueued_jobs
        end
      end
    end

    connection.reload
    assert_equal "healthy", connection.health_status
    assert_nil connection.last_error_class
    assert connection.last_import_succeeded_at?
    assert_equal 2, client.calls.size
    assert_empty reporter.reports
    assert_no_enqueued_jobs
  end

  test "marks and reports a transient EBICS failure only after three hourly retries" do
    connection = ebics_connection
    client = ScriptedDownload.new(Array.new(4) { invalid_response_error })
    reporter = ErrorRecorder.new

    with_rails_error(reporter) do
      with_ebics_download(client) do
        travel_to Time.zone.local(2026, 7, 27, 4) do
          Scheduled::BillingPaymentsProcessorJob.perform_later
          3.times do |index|
            perform_enqueued_jobs

            assert_equal "healthy", connection.reload.health_status
            assert_nil connection.last_error_class
            assert_empty reporter.reports
            assert_hourly_retry(attempt: index + 1)
          end

          perform_enqueued_jobs
        end
      end
    end

    assert_equal "errored", connection.reload.health_status
    assert_equal "Billing::EBICS::BtfClient::InvalidResponseError", connection.last_error_class
    assert_equal 1, reporter.reports.size
    assert_instance_of Billing::EBICS::BtfClient::InvalidResponseError, reporter.reports.first.first
    assert_equal 4, client.calls.size
    assert_no_enqueued_jobs
  end

  test "retries an EBICS read timeout hourly instead of the 20 minute job retry" do
    connection = ebics_connection
    client = ScriptedDownload.new([ Net::ReadTimeout.new("execution expired") ])
    reporter = ErrorRecorder.new

    with_rails_error(reporter) do
      with_ebics_download(client) do
        travel_to Time.zone.local(2026, 7, 27, 4) do
          Scheduled::BillingPaymentsProcessorJob.perform_later
          perform_enqueued_jobs

          assert_equal "healthy", connection.reload.health_status
          assert_empty reporter.reports
          assert_hourly_retry(attempt: 1)
        end
      end
    end
  end

  test "marks and reports an EBICS user-state error without retrying" do
    connection = ebics_connection
    client = ScriptedDownload.new([ client_error("091002") ])
    reporter = ErrorRecorder.new

    with_rails_error(reporter) do
      with_ebics_download(client) do
        Scheduled::BillingPaymentsProcessorJob.perform_later
        perform_enqueued_jobs
      end
    end

    assert_equal "errored", connection.reload.health_status
    assert_equal "Billing::EBICS::ClientError", connection.last_error_class
    assert_equal "EBICS response 091002", connection.last_error_message
    assert_equal 1, reporter.reports.size
    assert_equal "091002", reporter.reports.first.first.response.return_code
    assert_no_enqueued_jobs
  end

  test "keeps payment processing failures immediate and off the hourly retry" do
    connection = ebics_connection
    client = ScriptedDownload.new([ RuntimeError.new("payment file could not be read") ])
    reporter = ErrorRecorder.new

    with_rails_error(reporter) do
      with_ebics_download(client) do
        travel_to Time.zone.local(2026, 7, 27, 4) do
          Scheduled::BillingPaymentsProcessorJob.perform_later
          perform_enqueued_jobs

          assert_equal "errored", connection.reload.health_status
          assert_equal "RuntimeError", connection.last_error_class
          assert_empty reporter.reports
          assert_nil scheduled_download_attempt(enqueued_jobs.sole)
          delay = enqueued_jobs.sole.fetch(:at) - Time.current.to_f
          assert_operator delay, :<, 1.hour
        end
      end
    end
  end

  test "skips a transient retry that would run on a later day" do
    connection = ebics_connection
    client = ScriptedDownload.new([ invalid_response_error ])

    with_ebics_download(client) do
      travel_to Time.zone.local(2026, 7, 27, 4) do
        Scheduled::BillingPaymentsProcessorJob.perform_later(
          download_attempt: 2,
          import_on: Date.new(2026, 7, 26).iso8601)
        perform_enqueued_jobs
      end
    end

    assert_empty client.calls
    assert_equal "healthy", connection.reload.health_status
    assert_no_enqueued_jobs
  end

  test "treats EBICS no-download-data as success without a retry" do
    connection = ebics_connection
    client = ScriptedDownload.new([
      Billing::EBICS::NoDownloadDataAvailable.new(StandardError.new("EBICS response 090005"))
    ])
    reporter = ErrorRecorder.new

    with_rails_error(reporter) do
      with_ebics_download(client) do
        Scheduled::BillingPaymentsProcessorJob.perform_later
        perform_enqueued_jobs
      end
    end

    assert_equal "healthy", connection.reload.health_status
    assert_nil connection.last_error_class
    assert connection.last_no_data_at?
    assert_empty reporter.reports
    assert_no_enqueued_jobs
  end

  private

  def assert_hourly_retry(attempt:)
    assert_equal [ "Scheduled::BillingPaymentsProcessorJob" ], enqueued_jobs.map { |job| job["job_class"] }
    job = enqueued_jobs.sole
    assert_equal attempt, scheduled_download_attempt(job)
    assert_equal Date.current.iso8601, scheduled_import_on(job)
    assert_equal "acme", job["arguments"].last["tenant"]
    delay = job.fetch(:at) - Time.current.to_f
    assert_in_delta 1.hour.to_i, delay, 2
  end

  def scheduled_download_attempt(job)
    download_kwargs(job)&.fetch("download_attempt", nil)
  end

  def scheduled_import_on(job)
    download_kwargs(job)&.fetch("import_on")
  end

  def download_kwargs(job)
    job["arguments"].find { |arg| arg.is_a?(Hash) && arg.key?("download_attempt") }
  end

  def with_ebics_download(client)
    with_rails_env("production") do
      Billing::EBICS::BtfClient.stub(:new, client) do
        yield
      end
    end
  end

  def ebics_connection
    org(country_code: "CH")
    BankConnection.delete_all
    BankConnection.create!(
      provider: "ebics",
      active: true,
      state: "ready",
      health_status: "healthy",
      last_import_succeeded_at: Time.zone.local(2026, 7, 1, 4),
      credentials: synthetic_ebics_credentials(user_id: "PARTICIPANTID", partner_id: "CLIENTID"),
      settings: {
        "protocol" => "H005",
        "downloads" => {
          "payments" => {
            "mode" => "btf",
            "btf" => Billing::EBICS::Btf::Presets.camt054(service_name: "REP", scope: "CH", version: "04")
          }
        }
      })
  end

  def invalid_response_error
    Billing::EBICS::TechnicalError.new(
      Billing::EBICS::BtfClient::InvalidResponseError.new("Invalid EBICS H005 response"))
  end

  def client_error(code)
    response = Struct.new(:return_code).new(code)
    Billing::EBICS::ClientError.new(Billing::EBICS::BtfClient::ResponseError.new(response))
  end

  class ScriptedDownload
    attr_reader :calls

    def initialize(steps)
      @steps = steps.dup
      @calls = []
    end

    def download_and_process(_operation, from:, to:)
      @calls << [ from, to ]
      step = @steps.shift
      raise "unexpected EBICS download" if step.nil?
      raise step if step.is_a?(Exception)

      yield step
    end
  end
end
