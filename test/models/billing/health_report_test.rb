# frozen_string_literal: true

require "test_helper"

class Billing::HealthReportTest < ActiveSupport::TestCase
  setup do
    BankConnection.delete_all
    org(name: "Ferme Acme", country_code: "CH")
  end

  test "table includes active EBICS connection health and key strength" do
    travel_to Time.zone.local(2026, 7, 5, 10, 30) do
      connection = create_ebics_connection(keysize: 4096)
      connection.mark_import_succeeded!(operation: { "mode" => "btf", "kind" => "payment_import" })

      table = Billing::HealthReport.new(tenant_names: [ "acme" ], now: Time.current).table.to_s

      assert_includes table, "Billing health — 2026-07-05 10:30"
      assert_includes table, "acme"
      assert_not_includes table, "Org"
      assert_not_includes table, "Ferme Acme"
      assert_includes table, "ebics / RAIFCHEC"
      assert_includes table, "🟢 healthy"
      assert_includes table, "ok 2026-07-05"
      assert_not_includes table, "ok 2026-07-05 10:30"
      assert_includes table, "EBICS H005"
      assert_includes table, "4096"
      assert_not_includes table, "4096-bit"
      assert_not_includes table, "rotated"
    end
  end

  test "rotation failure note keeps the active key strength trace" do
    create_ebics_connection(keysize: 2048, rotation_state: "rotation_failed")

    table = Billing::HealthReport.new(tenant_names: [ "acme" ]).table.to_s

    assert_includes table, "2048"
    assert_includes table, "HCS failed; kept 2048"
    assert_not_includes table, "rotation_failed"
  end

  test "provider filter matches bank name and hides non-matching connections" do
    create_connection(provider: "bunq", name: "bunq")

    assert_empty Billing::HealthReport.new(tenant_names: [ "acme" ], provider: "ebics").rows

    rows = Billing::HealthReport.new(tenant_names: [ "acme" ], provider: "bunq").rows

    assert_equal 1, rows.size
    assert_equal "bunq / bunq", rows.first.fetch(:bank)
  end

  test "reports missing active connection when unfiltered" do
    row = Billing::HealthReport.new(tenant_names: [ "acme" ]).rows.first

    assert_equal "acme", row.fetch(:tenant)
    assert_equal "🔴 missing", row.fetch(:health)
    assert_equal "No active bank connection", row.fetch(:notes)
  end

  test "reports no-data warning after grace period and missing payment reports immediately" do
    travel_to Time.zone.local(2026, 7, 15, 10, 0) do
      connection = create_ebics_connection(keysize: 4096)
      connection.update_columns(
        health_status: "healthy",
        last_no_data_at: 1.hour.ago,
        status_details: {
          "onboarding" => {
            "state" => "finalized",
            "finalized_at" => 8.days.ago.iso8601
          }
        })

      row = Billing::HealthReport.new(tenant_names: [ "acme" ], now: Time.current).rows.first
      assert_equal "🟡 warning", row.fetch(:health)
      assert_includes row.fetch(:notes), "no payment data yet"

      connection.update_columns(
        capabilities: {
          "h005" => {
            "admin_orders" => { "HTD" => { "status" => "ok" } },
            "htd_btf_downloads" => []
          }
        })
      row = Billing::HealthReport.new(tenant_names: [ "acme" ], now: Time.current).rows.first
      assert_equal "🟡 warning", row.fetch(:health)
      assert_includes row.fetch(:notes), "camt.054 not advertised"
    end
  end

  private

  def create_ebics_connection(keysize: 2048, rotation_state: keysize >= 4096 ? "rotated" : "candidate")
    create_connection(
      provider: "ebics",
      name: "RAIFCHEC",
      credentials: synthetic_ebics_credentials(secret: secret, keysize: keysize, host_id: "RAIFCHEC"),
      settings: {
        "protocol" => "H005",
        "downloads" => {
          "payments" => {
            "mode" => "btf",
            "btf" => Billing::EBICS::Btf::Presets.camt054(
              service_name: "REP",
              scope: "CH",
              version: "04")
          }
        }
      },
      status_details: {
        "key_rotation" => {
          "state" => rotation_state
        }
      })
  end

  def create_connection(provider:, name:, credentials: credentials_for(provider), settings: {}, status_details: {})
    BankConnection.create!(
      provider: provider,
      name: name,
      active: true,
      state: "ready",
      credentials: credentials,
      settings: settings,
      status_details: status_details)
  end

  def credentials_for(provider)
    case provider
    when "bunq"
      {
        private_key: cached_rsa_key(2048, :bunq).to_pem,
        installation_token: "test_installation_token",
        api_key: "test_api_key",
        user_id: 12345,
        monetary_account_id: 67890
      }
    else
      { account_number: "123", contract_password: "secret", password: "secret" }
    end
  end

  def secret
    "test-passphrase-value"
  end
end
