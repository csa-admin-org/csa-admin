# frozen_string_literal: true

require "test_helper"

class BankConnection::RuntimeAdapterTest < ActiveSupport::TestCase
  setup do
    BankConnection.delete_all
  end

  test "process_payments! marks no data when adapter returns empty array" do
    connection = create_connection(provider: "bunq", credentials: { api_key: "secret" })
    adapter = FakeAdapter.new(payments_data: [])
    runtime_adapter = BankConnection::RuntimeAdapter.new(connection, adapter)

    assert runtime_adapter.process_payments!

    connection.reload
    assert_equal "healthy", connection.health_status
    assert connection.last_import_attempted_at?
    assert connection.last_no_data_at?
    assert_nil connection.last_import_succeeded_at
    assert_nil connection.last_error_class
    assert_equal 0, connection.status_details.dig("last_import", "files_count")
    assert_equal({
      "mode" => "provider_api",
      "provider" => "bunq",
      "kind" => "payment_import"
    }, connection.status_details.dig("last_import", "operation"))
  end

  test "process_payments! marks error, adds Appsignal tags, and re-raises on failure" do
    connection = create_connection(provider: "bunq", name: "Bunq", credentials: { api_key: "secret" })
    adapter = FakeAdapter.new(payments_error: RuntimeError.new("secret token leaked"))
    runtime_adapter = BankConnection::RuntimeAdapter.new(connection, adapter)
    captured_tags = nil

    Appsignal.stub(:add_tags, ->(**tags) { captured_tags = tags }) do
      error = assert_raises(RuntimeError) { runtime_adapter.process_payments! }
      assert_equal "secret token leaked", error.message
    end

    connection.reload
    assert_equal "errored", connection.health_status
    assert connection.last_import_attempted_at?
    assert_equal "RuntimeError", connection.last_error_class
    assert_equal "Payment import failed", connection.last_error_message
    assert_equal "payment_import", connection.status_details.dig("last_error", "operation_kind")
    assert_not_includes connection.status_details.to_json, "secret token leaked"
    assert_equal({
      "tenant" => "acme",
      "bank_connection_id" => connection.id,
      "bank" => "Bunq",
      "provider" => "bunq",
      "operation_kind" => "payment_import"
    }, captured_tags)
  end

  test "sepa_direct_debit_upload marks attempted and succeeded with order_id" do
    connection = create_connection(provider: "mock", credentials: { password: "secret" })
    adapter = FakeAdapter.new(upload_result: [ "tx-123", "N042" ])
    runtime_adapter = BankConnection::RuntimeAdapter.new(connection, adapter)

    result = runtime_adapter.sepa_direct_debit_upload("<Document/>")

    assert_equal [ "tx-123", "N042" ], result
    assert_equal "<Document/>", adapter.uploaded_document
    connection.reload
    assert_equal "healthy", connection.health_status
    assert connection.last_upload_attempted_at?
    assert connection.last_upload_succeeded_at?
    assert_nil connection.last_error_class
    assert_equal "N042", connection.status_details.dig("last_upload", "order_id")
    assert_equal({
      "mode" => "provider_api",
      "provider" => "mock",
      "kind" => "sepa_direct_debit_upload"
    }, connection.status_details.dig("last_upload", "operation"))
  end

  test "sepa_direct_debit_upload marks error, reports safe context, and re-raises on failure" do
    connection = create_connection(provider: "mock", name: "MockBank", credentials: { password: "secret" })
    adapter = FakeAdapter.new(upload_error: RuntimeError.new("DE89370400440532013000 rejected"))
    runtime_adapter = BankConnection::RuntimeAdapter.new(connection, adapter)
    error_recorder = ErrorRecorder.new

    with_rails_error(error_recorder) do
      error = assert_raises(RuntimeError) do
        runtime_adapter.sepa_direct_debit_upload("<Document/>")
      end
      assert_equal "DE89370400440532013000 rejected", error.message
    end

    connection.reload
    assert_equal "errored", connection.health_status
    assert connection.last_upload_attempted_at?
    assert_nil connection.last_upload_succeeded_at
    assert_equal "RuntimeError", connection.last_error_class
    assert_equal "SEPA direct debit upload failed", connection.last_error_message
    assert_equal "sepa_direct_debit_upload", connection.status_details.dig("last_error", "operation_kind")
    assert_equal({
      "mode" => "provider_api",
      "provider" => "mock",
      "kind" => "sepa_direct_debit_upload"
    }, connection.status_details.dig("last_error", "operation"))
    assert_not_includes connection.status_details.to_json, "DE89370400440532013000"

    assert_equal 1, error_recorder.reports.size
    reported_error, context = error_recorder.reports.first
    assert_instance_of RuntimeError, reported_error
    assert_equal "sepa_direct_debit_upload", context["operation_kind"]
    assert_equal connection.id, context["bank_connection_id"]
    assert_equal "mock", context["provider"]
    assert_equal({
      "mode" => "provider_api",
      "provider" => "mock",
      "kind" => "sepa_direct_debit_upload"
    }, context["operation"])
  end

  test "delegates missing methods to adapter" do
    connection = create_connection(provider: "mock", credentials: { password: "secret" })
    adapter = FakeAdapter.new(custom_value: :ok)
    runtime_adapter = BankConnection::RuntimeAdapter.new(connection, adapter)

    assert_equal :ok, runtime_adapter.custom_value
  end

  private

  def create_connection(provider:, credentials:, name: nil)
    BankConnection.create!(
      provider: provider,
      name: name,
      active: true,
      state: "ready",
      credentials: credentials)
  end

  class FakeAdapter
    attr_reader :uploaded_document, :custom_value

    def initialize(payments_data: [], payments_error: nil, upload_result: nil, upload_error: nil, custom_value: nil)
      @payments_data = payments_data
      @payments_error = payments_error
      @upload_result = upload_result
      @upload_error = upload_error
      @custom_value = custom_value
    end

    def payments_data
      raise @payments_error if @payments_error

      @payments_data
    end

    def sepa_direct_debit_upload(document)
      @uploaded_document = document
      raise @upload_error if @upload_error

      @upload_result
    end
  end
end
