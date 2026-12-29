# frozen_string_literal: true

require "test_helper"
require "minitest/mock"

class Scheduled::EBICSCapabilitiesMonitorJobTest < ActiveJob::TestCase
  setup do
    BankConnection.delete_all
    org(country_code: "CH", features: [], sepa_creditor_identifier: nil)
  end

  test "skips when there is no active EBICS bank connection" do
    BankConnection.create!(
      provider: "bunq",
      active: true,
      state: "ready",
      health_status: "healthy",
      credentials: { api_key: "secret", monetary_account_id: "123456" })
    called = false

    travel_to Time.zone.local(2026, 7, 5, 5, 0) do # Sunday
      Billing::EBICS::CapabilitiesMonitor.stub(:new, ->(**) { called = true }) do
        Scheduled::EBICSCapabilitiesMonitorJob.new.perform
      end
    end

    assert_not called
  end

  test "skips inactive EBICS connections even with warning capabilities" do
    BankConnection.create!(
      provider: "ebics",
      active: false,
      state: "waiting_for_bank",
      health_status: "warning",
      credentials: ebics_credentials,
      settings: swiss_settings,
      status_details: {
        "last_capabilities_check" => {
          "status" => "warning",
          "checked_at" => "2026-07-05T05:01:00Z",
          "warnings" => [ "EBICS capabilities admin-order check failed" ]
        }
      })
    called = false

    travel_to Time.zone.local(2026, 7, 6, 5, 0) do # Monday
      Billing::EBICS::CapabilitiesMonitor.stub(:new, ->(**) { called = true }) do
        Scheduled::EBICSCapabilitiesMonitorJob.new.perform
      end
    end

    assert_not called
  end

  test "keeps healthy connections on the weekly sunday schedule without duplicating same-day checks" do
    connection = create_ebics_connection(
      status_details: {
        "last_capabilities_check" => {
          "status" => "healthy",
          "checked_at" => Time.zone.local(2026, 7, 5, 5, 1).iso8601,
          "warnings" => []
        }
      })
    checks = []

    (6..11).each do |day| # Monday through Saturday
      travel_to Time.zone.local(2026, 7, day, 5, 0) do
        with_capabilities_report(swiss_capabilities_report, checks: checks) do
          Scheduled::EBICSCapabilitiesMonitorJob.new.perform
        end
      end
    end

    assert_empty checks

    travel_to Time.zone.local(2026, 7, 12, 5, 0) do # Sunday
      with_capabilities_report(swiss_capabilities_report, checks: checks) do
        Scheduled::EBICSCapabilitiesMonitorJob.new.perform
        # A second run on the same Sunday does not duplicate the healthy check.
        Scheduled::EBICSCapabilitiesMonitorJob.new.perform
      end
    end

    assert_equal [ Time.zone.local(2026, 7, 12, 5, 0) ], checks
    assert_equal "healthy", connection.reload.status_details.dig("last_capabilities_check", "status")
  end

  test "retries warning checks daily even after healthy or no-data imports and returns to weekly once clean" do
    connection = create_ebics_connection(
      health_status: "healthy",
      last_no_data_at: Time.zone.local(2026, 7, 6, 4, 0),
      status_details: {
        "last_capabilities_check" => {
          "status" => "warning",
          "checked_at" => Time.zone.local(2026, 7, 5, 5, 1).iso8601,
          "warnings" => [ "EBICS capabilities admin-order check failed" ]
        }
      })
    checks = []
    reporter = ErrorRecorder.new

    # Monday: still warning (admin orders fail with timeout)
    travel_to Time.zone.local(2026, 7, 6, 5, 0) do
      with_rails_error(reporter) do
        with_capabilities_report(failed_admin_orders_report, checks: checks) do
          Scheduled::EBICSCapabilitiesMonitorJob.new.perform
        end
      end
    end

    connection.reload
    assert_equal 1, checks.size
    assert_equal "warning", connection.status_details.dig("last_capabilities_check", "status")
    assert_equal [
      "EBICS capabilities admin-order check failed",
      "EBICS capabilities admin-order check failed"
    ], connection.status_details.dig("last_capabilities_check", "warnings")

    # Tuesday 04:00: no-data import resets health_status to healthy, but warning stays
    travel_to Time.zone.local(2026, 7, 7, 4, 0) do
      connection.mark_no_data!
    end
    assert_equal "healthy", connection.reload.health_status

    # Tuesday 05:00: daily retry runs and gets a clean capabilities report
    travel_to Time.zone.local(2026, 7, 7, 5, 0) do
      with_capabilities_report(swiss_capabilities_report, checks: checks) do
        Scheduled::EBICSCapabilitiesMonitorJob.new.perform
      end
    end

    connection.reload
    assert_equal 2, checks.size
    assert_equal "healthy", connection.health_status
    assert_equal "healthy", connection.status_details.dig("last_capabilities_check", "status")
    assert_empty connection.status_details.dig("last_capabilities_check", "warnings")
    assert_nil connection.last_error_class

    # Wednesday through Saturday: skipped now that capabilities are healthy
    (8..11).each do |day|
      travel_to Time.zone.local(2026, 7, day, 5, 0) do
        with_capabilities_report(swiss_capabilities_report, checks: checks) do
          Scheduled::EBICSCapabilitiesMonitorJob.new.perform
        end
      end
    end
    assert_equal 2, checks.size

    # Sunday: back on the regular weekly schedule
    travel_to Time.zone.local(2026, 7, 12, 5, 0) do
      with_capabilities_report(swiss_capabilities_report, checks: checks) do
        Scheduled::EBICSCapabilitiesMonitorJob.new.perform
      end
    end
    assert_equal 3, checks.size
  end

  test "retries failed checks daily even after another error overwrites last_error and returns to weekly once clean" do
    connection = create_ebics_connection(
      status_details: {
        "last_capabilities_check" => {
          "status" => "healthy",
          "checked_at" => Time.zone.local(2026, 6, 28, 5, 0).iso8601,
          "warnings" => []
        }
      })
    reporter = ErrorRecorder.new

    # Sunday: capabilities check raises an unexpected error
    travel_to Time.zone.local(2026, 7, 5, 5, 0) do
      with_rails_error(reporter) do
        Billing::EBICS::CapabilitiesReport.stub(:new, ->(**) { raise RuntimeError, "bank unreachable" }) do
          assert_raises(RuntimeError) do
            Scheduled::EBICSCapabilitiesMonitorJob.new.perform
          end
        end
      end
    end

    connection.reload
    assert_equal "errored", connection.health_status
    assert_equal "failed", connection.status_details.dig("last_capabilities_check", "status")

    # Monday 04:00: payment download fails and overwrites last_error
    travel_to Time.zone.local(2026, 7, 6, 4, 0) do
      connection.mark_error!(Net::OpenTimeout.new("execution expired"), operation_kind: "payment_download")
    end
    assert_equal "payment_download", connection.reload.status_details.dig("last_error", "operation_kind")

    # Monday 05:00: capabilities check still retries daily and recovers cleanly
    checks = []
    travel_to Time.zone.local(2026, 7, 6, 5, 0) do
      with_capabilities_report(swiss_capabilities_report, checks: checks) do
        Scheduled::EBICSCapabilitiesMonitorJob.new.perform
      end
    end

    connection.reload
    assert_equal 1, checks.size
    assert_equal "healthy", connection.status_details.dig("last_capabilities_check", "status")

    # Tuesday: skipped now that capabilities are healthy
    travel_to Time.zone.local(2026, 7, 7, 5, 0) do
      with_capabilities_report(swiss_capabilities_report, checks: checks) do
        Scheduled::EBICSCapabilitiesMonitorJob.new.perform
      end
    end
    assert_equal 1, checks.size
  end

  test "picks up pre-existing failed capabilities checks recorded only in last_error" do
    connection = create_ebics_connection(
      health_status: "healthy",
      status_details: {
        "last_capabilities_check" => {
          "status" => "healthy",
          "checked_at" => Time.zone.local(2026, 6, 28, 5, 0).iso8601,
          "warnings" => []
        },
        "last_error" => {
          "operation_kind" => "capabilities_check",
          "occurred_at" => Time.zone.local(2026, 7, 5, 5, 1).iso8601,
          "error_class" => "Net::OpenTimeout"
        }
      })
    checks = []

    travel_to Time.zone.local(2026, 7, 6, 5, 0) do # Monday
      with_capabilities_report(swiss_capabilities_report, checks: checks) do
        Scheduled::EBICSCapabilitiesMonitorJob.new.perform
      end
    end

    assert_equal 1, checks.size
    assert_equal "healthy", connection.reload.status_details.dig("last_capabilities_check", "status")

    travel_to Time.zone.local(2026, 7, 7, 5, 0) do # Tuesday
      with_capabilities_report(swiss_capabilities_report, checks: checks) do
        Scheduled::EBICSCapabilitiesMonitorJob.new.perform
      end
    end

    assert_equal 1, checks.size
  end

  test "does not retry capabilities daily for a payment download error when capabilities are healthy" do
    create_ebics_connection(
      health_status: "errored",
      status_details: {
        "last_capabilities_check" => {
          "status" => "healthy",
          "checked_at" => Time.zone.local(2026, 7, 5, 5, 0).iso8601,
          "warnings" => []
        },
        "last_error" => {
          "operation_kind" => "payment_download",
          "occurred_at" => Time.zone.local(2026, 7, 6, 4, 0).iso8601,
          "error_class" => "Net::OpenTimeout"
        }
      })
    checks = []

    travel_to Time.zone.local(2026, 7, 6, 5, 0) do # Monday
      with_capabilities_report(swiss_capabilities_report, checks: checks) do
        Scheduled::EBICSCapabilitiesMonitorJob.new.perform
      end
    end

    assert_empty checks
  end

  test "daily recheck only performs read-only HTD and HAA admin orders" do
    connection = create_ebics_connection(
      health_status: "healthy",
      status_details: {
        "last_capabilities_check" => {
          "status" => "warning",
          "checked_at" => Time.zone.local(2026, 7, 5, 5, 1).iso8601,
          "warnings" => [ "EBICS capabilities admin-order check failed" ]
        }
      })
    btf_client = ReadOnlyBtfClient.new

    travel_to Time.zone.local(2026, 7, 6, 5, 0) do # Monday
      Billing::EBICS::BtfClient.stub(:new, ->(*_args, **_kwargs) { btf_client }) do
        Scheduled::EBICSCapabilitiesMonitorJob.new.perform
      end
    end

    assert_equal %w[HTD HAA], btf_client.admin_orders
    assert_equal "healthy", connection.reload.status_details.dig("last_capabilities_check", "status")
    assert_empty connection.status_details.dig("last_capabilities_check", "warnings")
  end

  private

  def create_ebics_connection(health_status: "healthy", last_no_data_at: nil, status_details: {})
    BankConnection.create!(
      provider: "ebics",
      name: "BCV",
      active: true,
      state: "ready",
      health_status: health_status,
      last_no_data_at: last_no_data_at,
      credentials: ebics_credentials,
      settings: swiss_settings,
      status_details: status_details)
  end

  def ebics_credentials
    @ebics_credentials ||= synthetic_ebics_credentials(
      host_id: "BCVDEBICS",
      user_id: "PARTICIPANTID",
      partner_id: "CLIENTID")
  end

  def swiss_settings
    {
      "protocol" => "H005",
      "downloads" => {
        "payments" => {
          "mode" => "btf",
          "btf" => Billing::EBICS::Btf::Presets.camt054(service_name: "REP", scope: "CH", version: "04")
        }
      }
    }
  end

  def swiss_capabilities_report
    service = Billing::EBICS::Btf::Presets.camt054(
      service_name: "REP",
      scope: "CH",
      version: "04").except("order_type")
    {
      "country_code" => "CH",
      "h005" => {
        "admin_orders" => {
          "HTD" => { "status" => "ok" },
          "HAA" => { "status" => "ok" }
        },
        "htd_btf_downloads" => [ { "admin_order_type" => "BTD", "service" => service } ],
        "htd_btf_uploads" => [],
        "haa_available_downloads" => []
      }
    }
  end

  def failed_admin_orders_report
    {
      "country_code" => "CH",
      "h005" => {
        "admin_orders" => {
          "HTD" => { "status" => "error", "class" => "Net::OpenTimeout", "category" => "unexpected" },
          "HAA" => { "status" => "error", "class" => "Net::OpenTimeout", "category" => "unexpected" }
        },
        "htd_btf_downloads" => [],
        "htd_btf_uploads" => [],
        "haa_available_downloads" => []
      }
    }
  end

  def with_capabilities_report(report, checks:)
    fake_report = Struct.new(:to_h).new(report)
    Billing::EBICS::CapabilitiesReport.stub(:new, ->(**) {
      checks << Time.current
      fake_report
    }) do
      yield
    end
  end

  class ReadOnlyBtfClient
    attr_reader :admin_orders

    def initialize
      @admin_orders = []
    end

    def admin_order(order_type)
      @admin_orders << order_type
      Billing::EBICS::BtfClient::AdminOrderResult.new(
        order_data: order_type == "HTD" ? htd_xml : haa_xml,
        receipt_sent: false)
    end

    private

    def htd_xml
      <<~XML
        <HTDResponseOrderData xmlns="urn:org:ebics:H005">
          <PartnerInfo>
            <AddressInfo/>
            <BankInfo><HostID>BCVDEBICS</HostID></BankInfo>
            <OrderInfo>
              <AdminOrderType>BTD</AdminOrderType>
              <Service>
                <ServiceName>REP</ServiceName>
                <Scope>CH</Scope>
                <Container containerType="ZIP"/>
                <MsgName version="04">camt.054</MsgName>
              </Service>
              <Description>Swiss camt.054</Description>
              <NumSigRequired>0</NumSigRequired>
            </OrderInfo>
          </PartnerInfo>
          <UserInfo>
            <UserID Status="0">PARTICIPANTID</UserID>
            <Permission>
              <AdminOrderType>BTD</AdminOrderType>
              <Service>
                <ServiceName>REP</ServiceName>
                <Scope>CH</Scope>
                <Container containerType="ZIP"/>
                <MsgName version="04">camt.054</MsgName>
              </Service>
            </Permission>
          </UserInfo>
        </HTDResponseOrderData>
      XML
    end

    def haa_xml
      <<~XML
        <HAAResponseOrderData xmlns="urn:org:ebics:H005">
          <Service>
            <ServiceName>REP</ServiceName>
            <Scope>CH</Scope>
            <Container containerType="ZIP"/>
            <MsgName version="04">camt.054</MsgName>
          </Service>
        </HAAResponseOrderData>
      XML
    end
  end
end
