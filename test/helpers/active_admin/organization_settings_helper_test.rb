# frozen_string_literal: true

require "test_helper"

class ActiveAdmin::OrganizationSettingsHelperTest < ActionView::TestCase
  include ActiveAdmin::OrganizationSettingsHelper

  setup do
    BankConnection.delete_all
  end

  test "setting groups keep every section in one fixed place" do
    expected = SETTING_GROUPS.flat_map(&:last)

    org(country_code: "DE", features: [])
    grouped = organization_setting_groups.flat_map { |group|
      group[:sections].map { |section| section[:key] }
    }
    assert_equal expected, grouped

    org(country_code: "CH", features: [])
    grouped = organization_setting_groups.flat_map { |group|
      group[:sections].map { |section| section[:key] }
    }
    assert_equal expected - [ "sepa" ], grouped

    pricing = organization_setting_groups.find { |group| group[:key] == "pricing_and_fees" }
    assert_includes pricing[:sections].map { |section| section[:key] }, "annual_fee"
    assert_equal "Organization", organization_setting_group_title("organization")
  end

  test "bank connection section is an always enabled core setting" do
    section = organization_setting_section(:bank_connection)

    assert_equal "bank_connection", section.fetch(:key)
    assert_equal :core, section.fetch(:kind)
    assert organization_setting_section_enabled?(section)
    assert organization_setting_section_available?(section)
    assert_not organization_setting_section_editable?(section)
  end

  test "bank connection panel title tags missing connection as unconfigured" do
    html = organization_setting_section_panel_title(:bank_connection)

    assert_includes html, 'data-status="unconfigured"'
    assert_includes html, I18n.t("active_admin.resources.organization.not_configured")
  end

  test "active EBICS connection display exposes protocol and compact health only" do
    org(country_code: "CH", features: [], sepa_creditor_identifier: nil)
    connection = BankConnection.create!(
      provider: "ebics",
      active: true,
      state: "ready",
      health_status: "healthy",
      credentials: synthetic_ebics_credentials,
      settings: h005_payment_settings,
      status_details: {
        "last_capabilities_check" => {
          "status" => "healthy",
          "checked_at" => "2026-07-05T08:30:00Z"
        }
      },
      last_no_data_at: Time.zone.parse("2026-07-05 08:00"))

    provider = organization_settings_bank_connection_provider(connection)

    assert_equal connection, organization_settings_bank_connection
    assert_equal "EBICS 3.0/H005 (2048-bits)", provider
    assert_includes organization_settings_bank_connection_health(connection), "Healthy"
    assert_includes organization_settings_bank_connection_health(connection), "data-status=\"healthy\""
    assert_not organization_settings_bank_connection_payment_automation_warning?(connection)
    assert_equal I18n.l(Date.new(2026, 7, 5), format: :short), organization_settings_bank_connection_last_import(connection)
    assert_not_includes provider, "secret"
    assert_not_includes provider, "PRIVATE KEY"
    assert_not_includes provider, "BTD"
    assert_not_includes provider, "Participant keys"
  end

  test "active EBICS card warns when payment download is missing" do
    connection = BankConnection.new(
      provider: "ebics",
      active: true,
      state: "ready",
      health_status: "healthy",
      credentials: synthetic_ebics_credentials,
      settings: { "protocol" => "H005" })
    connection.save!(validate: false)

    assert organization_settings_bank_connection_payment_automation_warning?(connection)
    assert_includes organization_settings_bank_connection_payment_automation(connection),
      "Payment download is not fully configured yet."
  end

  test "active EBICS card warns while payment automation verification is pending" do
    org(country_code: "CH", features: [], sepa_creditor_identifier: nil)
    connection = BankConnection.create!(
      provider: "ebics",
      active: true,
      state: "ready",
      health_status: "healthy",
      credentials: synthetic_ebics_credentials,
      settings: h005_payment_settings)

    assert organization_settings_bank_connection_payment_automation_warning?(connection)
    assert_includes organization_settings_bank_connection_payment_automation(connection),
      "Payment automation verification is pending."
  end

  test "active EBICS card warns when SEPA upload configuration is missing" do
    german_org(sepa_creditor_identifier: "DE98ZZZ09999999999")
    connection = BankConnection.new(
      provider: "ebics",
      active: true,
      state: "ready",
      health_status: "healthy",
      credentials: synthetic_ebics_credentials,
      settings: h005_payment_settings,
      status_details: {
        "last_capabilities_check" => {
          "status" => "healthy",
          "checked_at" => "2026-07-05T08:30:00Z"
        }
      })
    connection.save!(validate: false)

    assert organization_settings_bank_connection_payment_automation_warning?(connection)
    assert_includes organization_settings_bank_connection_payment_automation(connection),
      "Direct debit upload is not fully configured yet."
  end

  test "active EBICS card names a missing payment report and hides the client error" do
    org(country_code: "CH", features: [], sepa_creditor_identifier: nil)
    connection = BankConnection.create!(
      provider: "ebics",
      active: true,
      state: "ready",
      health_status: "errored",
      last_error_class: "Billing::EBICS::ClientError",
      last_error_message: "EBICS response 090003",
      credentials: synthetic_ebics_credentials,
      settings: h005_payment_settings,
      capabilities: {
        "h005" => {
          "htd_btf_downloads" => [
            {
              "admin_order_type" => "BTD",
              "service" => {
                "service_name" => "STM",
                "scope" => "CH",
                "container" => "ZIP",
                "message_name" => "camt.052",
                "version" => "04"
              }
            }
          ]
        }
      })

    assert organization_settings_bank_connection_payment_automation_warning?(connection)
    assert_includes organization_settings_bank_connection_payment_automation(connection),
      "The bank does not offer camt.054 payment reports. Contact the bank to enable them."
    assert_includes organization_settings_bank_connection_health(connection), "Warning"
    assert_not_includes organization_settings_bank_connection_health(connection), "Error"
    assert_not organization_settings_bank_connection_error?(connection)
  end

  test "active EBICS card warns when no payment data has been received past the grace period" do
    org(country_code: "CH", features: [], sepa_creditor_identifier: nil)
    connection = BankConnection.create!(
      provider: "ebics",
      active: true,
      state: "ready",
      health_status: "healthy",
      credentials: synthetic_ebics_credentials,
      settings: h005_payment_settings,
      status_details: {
        "onboarding" => {
          "state" => "finalized",
          "finalized_at" => 8.days.ago.iso8601
        },
        "last_capabilities_check" => {
          "status" => "healthy",
          "checked_at" => 1.day.ago.iso8601
        }
      },
      last_no_data_at: 1.hour.ago)

    assert organization_settings_bank_connection_payment_automation_warning?(connection)
    assert_includes organization_settings_bank_connection_payment_automation(connection),
      "No camt.054 payment data has been received yet."
    assert_includes organization_settings_bank_connection_health(connection), "Warning"
    assert_includes organization_settings_bank_connection_health(connection), "data-status=\"warning\""
    assert_not organization_settings_bank_connection_error?(connection)
  end

  test "active EBICS card warns when payment automation needs review" do
    org(country_code: "CH", features: [], sepa_creditor_identifier: nil)
    connection = BankConnection.create!(
      provider: "ebics",
      active: true,
      state: "ready",
      health_status: "healthy",
      credentials: synthetic_ebics_credentials,
      settings: h005_payment_settings,
      status_details: {
        "last_capabilities_check" => {
          "status" => "warning",
          "checked_at" => "2026-07-05T08:30:00Z"
        }
      })

    assert organization_settings_bank_connection_payment_automation_warning?(connection)
    assert_includes organization_settings_bank_connection_payment_automation(connection),
      "Payment automation needs review."
  end

  test "active EBICS card warns when the last capabilities check failed" do
    org(country_code: "CH", features: [], sepa_creditor_identifier: nil)
    connection = BankConnection.create!(
      provider: "ebics",
      active: true,
      state: "ready",
      health_status: "healthy",
      credentials: synthetic_ebics_credentials,
      settings: h005_payment_settings,
      status_details: {
        "last_capabilities_check" => {
          "status" => "failed",
          "checked_at" => "2026-07-05T08:30:00Z"
        }
      })

    assert organization_settings_bank_connection_payment_automation_warning?(connection)
    assert_includes organization_settings_bank_connection_payment_automation(connection),
      "Payment automation needs review."
  end

  test "active bunq connection display exposes the monetary account id" do
    connection = BankConnection.create!(
      provider: "bunq",
      active: true,
      state: "ready",
      health_status: "healthy",
      credentials: {
        monetary_account_id: "123456",
        api_key: "secret"
      })

    assert_equal "Bunq 123456", organization_settings_bank_connection_provider(connection)
    assert_not_includes organization_settings_bank_connection_provider(connection), "secret"
  end

  test "healthy no-data import stays healthy and shows only the date" do
    connection = BankConnection.create!(
      provider: "bunq",
      active: true,
      state: "ready",
      health_status: "healthy",
      credentials: { api_key: "secret", monetary_account_id: "123456" },
      last_no_data_at: Time.zone.parse("2026-07-05 08:00"))

    assert_includes organization_settings_bank_connection_health(connection), "Healthy"
    assert_equal I18n.l(Date.new(2026, 7, 5), format: :short), organization_settings_bank_connection_last_import(connection)
    assert_not_includes organization_settings_bank_connection_last_import(connection), "data"
  end

  test "invalid response error explains the bank failure instead of the exception class" do
    connection = BankConnection.new(
      provider: "ebics",
      active: true,
      state: "ready",
      health_status: "errored",
      last_error_class: "Billing::EBICS::BtfClient::InvalidResponseError",
      last_error_message: "Invalid EBICS H005 response")
    other = BankConnection.new(
      provider: "ebics",
      active: true,
      state: "ready",
      health_status: "errored",
      last_error_class: "Billing::EBICS::TechnicalError")

    message = I18n.t("active_admin.resources.organization.bank_connection.error_labels.unexpected_response")
    html = organization_settings_bank_connection_error(connection)

    assert organization_settings_bank_connection_error?(connection)
    assert_bank_connection_error html, message
    assert_bank_connection_error organization_settings_bank_connection_error(other), "Technical error"
    assert_not_includes html, "Invalid response error"
    I18n.with_locale(:fr) do
      assert_bank_connection_error organization_settings_bank_connection_error(connection),
        "La banque a renvoyé une réponse inattendue, probablement une restriction ou une panne de son côté. Les paiements seront récupérés dès que la connexion fonctionnera à nouveau."
    end
  end

  test "latest error display does not expose raw provider messages" do
    healthy = BankConnection.new(provider: "bunq", health_status: "healthy", last_error_message: "hidden")
    capability_warning = BankConnection.new(
      provider: "ebics",
      health_status: "warning",
      last_error_class: "UnexpectedEBICSCapability")
    errored = BankConnection.new(
      provider: "bunq",
      health_status: "errored",
      last_error_class: "Billing::Bunq::AuthenticationError",
      last_error_message: "authentication failed with secret token")

    assert_not organization_settings_bank_connection_error?(healthy)
    assert_not organization_settings_bank_connection_error?(capability_warning)
    assert organization_settings_bank_connection_error?(errored)
    assert_includes organization_settings_bank_connection_error(healthy), "Not configured"
    assert_not_includes organization_settings_bank_connection_error(healthy), "bank-connection-error"
    assert_bank_connection_error organization_settings_bank_connection_error(errored), "Authentication error"
    assert_not_includes organization_settings_bank_connection_error(errored), "secret"

    ebics_user_rejected = BankConnection.new(
      provider: "ebics",
      active: false,
      state: "errored",
      health_status: "errored",
      last_error_class: "Billing::EBICS::TechnicalError",
      status_details: {
        "onboarding" => {
          "stage" => "submit_ini",
          "failure_reason" => "user_or_partner_rejected"
        }
      })
    ebics_generic_failure = BankConnection.new(
      provider: "ebics",
      active: false,
      state: "errored",
      health_status: "errored",
      last_error_class: "Billing::EBICS::UnsupportedOperation")

    assert_bank_connection_error organization_settings_bank_connection_error(ebics_user_rejected),
      I18n.t("active_admin.resources.organization.bank_connection.setup_error_labels.user_or_partner_rejected")
    assert_bank_connection_error organization_settings_bank_connection_error(ebics_generic_failure),
      I18n.t("active_admin.resources.organization.bank_connection.setup_error_labels.generic")
  end

  test "errored import shows the failed import date instead of an old no-data date" do
    connection = BankConnection.create!(
      provider: "bunq",
      active: true,
      state: "ready",
      health_status: "errored",
      last_error_class: "Billing::Bunq::AuthenticationError",
      last_no_data_at: Time.zone.parse("2026-09-03 08:00"),
      last_import_attempted_at: Time.zone.parse("2026-09-04 02:00"),
      credentials: { api_key: "secret", monetary_account_id: "123456" })

    assert_includes organization_settings_bank_connection_last_import(connection),
      I18n.t("active_admin.resources.organization.bank_connection.last_import_failed",
        date: I18n.l(Date.new(2026, 9, 4), format: :short))
  end

  test "ongoing EBICS setup is selected when no active connection exists" do
    connection = BankConnection.create!(
      provider: "ebics",
      name: "HOSTID",
      active: false,
      state: "waiting_for_bank",
      health_status: "unknown",
      status_details: {
        "onboarding" => {
          "state" => "waiting_for_bank",
          "ini_submitted_at" => "2026-07-05T08:00:00Z",
          "hia_submitted_at" => "2026-07-05T08:01:00Z"
        }
      })

    assert_equal connection, organization_settings_bank_connection
    assert organization_settings_bank_connection_setup?(connection)
    assert_includes organization_settings_bank_connection_onboarding_state(connection), "Waiting for bank"
    assert_includes organization_settings_bank_connection_onboarding_state(connection), "data-status=\"waiting\""

    connection.update!(status_details: { "onboarding" => { "state" => "ini_submitted" } })
    assert_includes organization_settings_bank_connection_onboarding_state(connection), "Initializing"
    assert_not_includes organization_settings_bank_connection_onboarding_state(connection), "INI submitted"
  end

  test "bank connection error markup keeps links and escapes plain text" do
    html = bank_connection_error("See <a href=\"/organization#bank_connection\">settings</a>".html_safe)
    plain = bank_connection_error("a < b")

    assert_includes html, '<a href="/organization#bank_connection">settings</a>'
    assert_includes plain, "a &lt; b"
    assert_not_includes plain, "<b>"
  end

  test "initialization letter link requires waiting for bank and submitted setup orders" do
    connection = BankConnection.create!(
      provider: "ebics",
      name: "HOSTID",
      active: false,
      state: "waiting_for_bank",
      health_status: "unknown",
      credentials: synthetic_ebics_onboarding_credentials,
      settings: { "protocol" => "H005" },
      status_details: {
        "onboarding" => {
          "state" => "waiting_for_bank",
          "target_bits" => 2048,
          "ini_submitted_at" => "2026-07-05T08:00:00Z",
          "hia_submitted_at" => "2026-07-05T08:01:00Z"
        }
      })

    assert organization_settings_bank_connection_letter_available?(connection)

    details = connection.status_details.to_h.deep_stringify_keys
    details["onboarding"] = details.fetch("onboarding").except("hia_submitted_at")
    connection.update!(status_details: details)
    assert_not organization_settings_bank_connection_letter_available?(connection)

    details["onboarding"] = details.fetch("onboarding").merge("hia_submitted_at" => "2026-07-05T08:01:00Z")
    connection.update!(state: "initializing", status_details: details)
    assert_not organization_settings_bank_connection_letter_available?(connection)
  end

  private

  def assert_bank_connection_error(html, message)
    assert_includes html, %(class="bank-connection-error")
    assert_includes html, "<p"
    assert_includes html, ERB::Util.html_escape(message)
  end

  def synthetic_ebics_onboarding_credentials
    synthetic_ebics_credentials.except("HOSTID.X002", "HOSTID.E002")
  end

  def h005_payment_settings
    {
      "protocol" => "H005",
      "downloads" => {
        "payments" => {
          "mode" => "btf",
          "btf" => Billing::EBICS::Btf::Presets.payment_download(country_code: "CH")
        }
      }
    }
  end
end
