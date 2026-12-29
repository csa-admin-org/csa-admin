# frozen_string_literal: true

require "test_helper"

class BankConnectionTest < ActiveSupport::TestCase
  include ActionMailer::TestHelper

  setup do
    BankConnection.delete_all
  end

  test "has no organization reference" do
    assert_not_includes BankConnection.column_names, "organization_id"
  end

  test "stores provider settings outside credentials" do
    connection = BankConnection.create!(
      provider: "ebics",
      active: false,
      state: "draft",
      credentials: ebics_credentials,
      settings: {
        "protocol" => "H004",
        "downloads" => {
          "payments" => {
            "mode" => "order_type",
            "order_type" => "Z54"
          }
        }
      })

    assert_equal ebics_credentials.stringify_keys, connection.credentials
    assert_equal "H004", connection.settings.dig("protocol")
    assert_equal "Z54", connection.settings.dig("downloads", "payments", "order_type")
    assert_not connection.credentials.key?("downloads")
  end

  test "accepts non-EBICS connections without operation settings" do
    connection = BankConnection.create!(
      provider: "bunq",
      active: true,
      state: "ready",
      credentials: { api_key: "secret" })

    assert_equal "bunq", connection.provider
    assert_empty connection.settings
  end

  test "redacts sensitive credentials recursively" do
    connection = BankConnection.new(
      provider: "bunq",
      credentials: {
        "api_key" => "api-secret",
        "user_id" => 123,
        "nested" => {
          "private_key" => "private-secret",
          "public_value" => "visible"
        },
        "pending_key_rotation" => {
          "keys" => "pending-key-secret",
          "public_digest" => "visible-digest"
        }
      })

    assert_equal({
      "api_key" => BankConnection::FILTERED,
      "user_id" => 123,
      "nested" => {
        "private_key" => BankConnection::FILTERED,
        "public_value" => "visible"
      },
      "pending_key_rotation" => {
        "keys" => BankConnection::FILTERED,
        "public_digest" => "visible-digest"
      }
    }, connection.redacted_credentials)
  end

  test "returns credential keys without values" do
    connection = BankConnection.new(
      provider: "ebics",
      credentials: ebics_credentials)

    assert_equal %w[client_id host_id keys participant_id secret url], connection.credential_keys
  end

  test "safe summary contains redacted credentials and status metadata" do
    connection = BankConnection.new(
      provider: "ebics",
      name: "HOSTID",
      active: true,
      state: "ready",
      health_status: "unknown",
      credentials: ebics_credentials,
      settings: { "protocol" => "H004" },
      capabilities: {
        "protocols" => %w[H004 H005],
        "access_token" => "secret-token"
      },
      status_details: {
        "last_check" => "ok",
        "client_secret" => "secret"
      })

    summary = connection.safe_summary

    assert_equal "ebics", summary["provider"]
    assert_equal "HOSTID", summary["name"]
    assert_equal BankConnection::FILTERED, summary.dig("credentials", "secret")
    assert_equal BankConnection::FILTERED, summary.dig("credentials", "keys")
    assert_equal "https://ebics.example.test", summary.dig("credentials", "url")
    assert_equal %w[client_id host_id keys participant_id secret url], summary["credential_keys"]
    assert_equal({ "protocol" => "H004" }, summary["settings"])
    assert_equal BankConnection::FILTERED, summary.dig("capabilities", "access_token")
    assert_equal BankConnection::FILTERED, summary.dig("status_details", "client_secret")
  end

  test "tracks import and upload health status" do
    connection = BankConnection.create!(
      provider: "ebics",
      active: true,
      state: "ready",
      credentials: ebics_credentials,
      settings: h005_settings)
    operation = Billing::EBICS::Operation.btf(
      Billing::EBICS::Btf::Presets.camt053(service_name: "EOP", scope: "DE"))

    connection.mark_import_attempted!(operation: operation)
    connection.mark_import_succeeded!(operation: operation, files_count: 2)
    connection.mark_upload_attempted!(operation: operation, invoice_id: 123)
    connection.mark_upload_succeeded!(operation: operation, invoice_id: 123, order_id: "N0DD")

    connection.reload
    assert_equal "healthy", connection.health_status
    assert connection.last_health_check_at?
    assert connection.last_import_attempted_at?
    assert connection.last_import_succeeded_at?
    assert connection.last_upload_attempted_at?
    assert connection.last_upload_succeeded_at?
    assert_nil connection.last_error_class
    assert_equal 2, connection.status_details.dig("last_import", "files_count")
    assert_equal "btf", connection.status_details.dig("last_import", "operation", "mode")
    assert_equal 123, connection.status_details.dig("last_upload", "invoice_id")
    assert_equal "N0DD", connection.status_details.dig("last_upload", "order_id")
  end

  test "tracks no data and errors" do
    connection = BankConnection.create!(
      provider: "ebics",
      active: true,
      state: "ready",
      credentials: ebics_credentials,
      settings: h005_settings)
    operation = Billing::EBICS::Operation.btf(
      Billing::EBICS::Btf::Presets.camt053(service_name: "EOP", scope: "DE"))

    connection.mark_no_data!(operation: operation)
    connection.reload
    assert_equal "healthy", connection.health_status
    assert connection.last_no_data_at?
    assert_nil connection.last_error_class

    provider_text = "secret member@example.test <Document>payment data</Document>"
    connection.mark_error!(RuntimeError.new(provider_text), operation: operation, operation_kind: "payment_download")
    connection.reload
    assert_equal "errored", connection.health_status
    assert_equal "RuntimeError", connection.last_error_class
    assert_equal "Payment download failed", connection.last_error_message
    assert_equal "payment_download", connection.status_details.dig("last_error", "operation_kind")
    assert_not_includes connection.attributes.to_json, provider_text
  end

  test "tracks capabilities health and warnings" do
    connection = BankConnection.create!(
      provider: "ebics",
      active: true,
      state: "ready",
      credentials: ebics_credentials,
      settings: h005_settings)

    connection.mark_capabilities_checked!(
      report: {
        "country_code" => "DE",
        "h005" => {
          "htd_btf_downloads" => [ { "service" => { "message_name" => "camt.053" } } ]
        }
      },
      status: "warning",
      warnings: [ "New EBICS BTF message version advertised" ])

    connection.reload
    assert_equal "warning", connection.health_status
    assert connection.last_health_check_at?
    assert_equal "DE", connection.capabilities.fetch("country_code")
    assert_equal "UnexpectedEBICSCapability", connection.last_error_class
    assert_equal "New EBICS BTF message version advertised", connection.last_error_message
    assert_equal [ "New EBICS BTF message version advertised" ], connection.status_details.dig("last_capabilities_check", "warnings")
  end

  test "returns EBICS key summary from encrypted credentials" do
    connection = BankConnection.new(
      provider: "ebics",
      credentials: synthetic_ebics_credentials)

    summary = connection.ebics_key_summary

    assert_equal %w[A006 E002 HOSTID.E002 HOSTID.X002 X002], summary.fetch("key_names")
    assert_operator summary.fetch("participant_key_min_bits"), :>=, 2048
    assert_operator summary.fetch("bank_key_min_bits"), :>=, 2048
  end

  test "returns empty EBICS key summary when credentials are incomplete" do
    connection = BankConnection.new(provider: "ebics", credentials: {})

    assert_empty connection.ebics_key_summary
  end

  test "returns redacted EBICS key inspection errors" do
    connection = BankConnection.new(
      provider: "ebics",
      credentials: ebics_credentials.merge("keys" => "invalid-key-data"))

    summary = connection.ebics_key_summary

    assert_equal "Unable to inspect EBICS keys", summary.dig("error", "message")
  end

  test "instantiates provider adapter" do
    connection = BankConnection.new(
      provider: "mock",
      credentials: { password: "secret" })

    assert_instance_of Billing::EBICSMock, connection.adapter
  end

  test "passes EBICS BTF settings to provider adapter" do
    connection = BankConnection.new(
      provider: "ebics",
      credentials: ebics_credentials,
      settings: {
        "downloads" => {
          "payments" => {
            "mode" => "btf",
            "btf" => Billing::EBICS::Btf::Presets.camt054(service_name: "REP", scope: "CH", version: "04")
          }
        }
      })

    operation = connection.adapter.operation_config.payment_download
    assert_equal "BTD", operation.order_type
    assert_equal "camt.054", operation.btf.fetch("message_name")
  end

  test "reports SEPA direct debit upload capability" do
    ebics = BankConnection.new(
      provider: "ebics",
      credentials: ebics_credentials,
      settings: sepa_direct_debit_upload_settings,
      capabilities: sepa_direct_debit_upload_capabilities)
    unadvertised_upload = BankConnection.new(
      provider: "ebics",
      credentials: ebics_credentials,
      settings: sepa_direct_debit_upload_settings)
    mismatched_version = BankConnection.new(
      provider: "ebics",
      credentials: ebics_credentials,
      settings: sepa_direct_debit_upload_settings,
      capabilities: sepa_direct_debit_upload_capabilities(version: "08"))
    matching_version = BankConnection.new(
      provider: "ebics",
      credentials: ebics_credentials,
      settings: sepa_direct_debit_upload_settings(version: "08"),
      capabilities: sepa_direct_debit_upload_capabilities(version: "08"))
    missing_upload_settings = BankConnection.new(provider: "ebics", credentials: ebics_credentials)
    legacy_upload_settings = BankConnection.new(
      provider: "ebics",
      credentials: ebics_credentials,
      settings: {
        "uploads" => {
          "sepa_direct_debit" => {
            "mode" => "order_type",
            "order_type" => "CDD"
          }
        }
      })
    bunq = BankConnection.new(provider: "bunq", credentials: { api_key: "secret" })
    mock = BankConnection.new(provider: "mock", credentials: { password: "secret" })

    assert ebics.sepa_direct_debit_upload?
    assert_not unadvertised_upload.sepa_direct_debit_upload?
    assert_not mismatched_version.sepa_direct_debit_upload?
    assert matching_version.sepa_direct_debit_upload?
    assert_not missing_upload_settings.sepa_direct_debit_upload?
    assert_not legacy_upload_settings.sepa_direct_debit_upload?
    assert_not bunq.sepa_direct_debit_upload?
    assert mock.sepa_direct_debit_upload?
  end

  test "keeps active scope separate from lifecycle state" do
    connection = BankConnection.create!(
      provider: "mock",
      active: true,
      state: "ready",
      credentials: { password: "secret" })

    assert connection.active?
    assert connection.ready?
    assert_equal [ connection ], BankConnection.active
    assert_equal [ connection ], BankConnection.ready
  end

  test "rejects active connections that are not ready" do
    connection = BankConnection.new(
      provider: "mock",
      active: true,
      state: "draft",
      credentials: { password: "secret" })

    assert_not_predicate connection, :valid?
    assert_includes connection.errors[:state], "must be ready when active"
  end

  test "validates active EBICS protocol credentials and BTF settings" do
    partial_onboarding = BankConnection.new(
      provider: "ebics",
      active: false,
      state: "initializing",
      credentials: {},
      settings: {})
    assert_predicate partial_onboarding, :valid?

    invalid_protocol = BankConnection.new(
      provider: "ebics",
      active: true,
      state: "ready",
      credentials: ebics_credentials,
      settings: h005_settings.merge("protocol" => "H004"))
    assert_not_predicate invalid_protocol, :valid?
    assert_includes invalid_protocol.errors[:settings], "must use EBICS protocol H005 when active"

    missing_credentials = BankConnection.new(
      provider: "ebics",
      active: true,
      state: "ready",
      credentials: ebics_credentials.except("secret"),
      settings: h005_settings)
    assert_not_predicate missing_credentials, :valid?
    assert_includes missing_credentials.errors[:credentials], "is missing required EBICS values: secret"

    incomplete_btd = BankConnection.new(
      provider: "ebics",
      active: true,
      state: "ready",
      credentials: ebics_credentials,
      settings: h005_settings.deep_merge("downloads" => { "payments" => { "btf" => { "container" => nil } } }))
    assert_not_predicate incomplete_btd, :valid?
    assert_includes incomplete_btd.errors[:settings], "must include a complete BTD payment download configuration"

    inconsistent_btu = BankConnection.new(
      provider: "ebics",
      active: true,
      state: "ready",
      credentials: ebics_credentials,
      settings: h005_settings.deep_merge(
        "uploads" => {
          "sepa_direct_debit" => {
            "mode" => "btf",
            "schema" => "pain.008.001.02",
            "btf" => Billing::EBICS::Btf::Presets.sepa_direct_debit_upload
          }
        }))
    assert_not_predicate inconsistent_btu, :valid?
    assert_includes inconsistent_btu.errors[:settings], "must use a PAIN.008 schema matching the configured BTU version"
  end

  test "ignores disabled legacy upload placeholders for organizations without SEPA" do
    org(sepa_creditor_identifier: nil)
    connection = BankConnection.new(
      provider: "ebics",
      active: true,
      state: "ready",
      credentials: ebics_credentials,
      settings: h005_settings.deep_merge(
        "uploads" => {
          "sepa_direct_debit" => {
            "mode" => "order_type",
            "order_type" => "CDD"
          }
        }))

    assert_predicate connection, :valid?
  end

  test "rejects legacy upload placeholders when the organization uses SEPA" do
    german_org(sepa_creditor_identifier: "DE98ZZZ09999999999")
    connection = BankConnection.new(
      provider: "ebics",
      active: true,
      state: "ready",
      credentials: ebics_credentials,
      settings: h005_settings.deep_merge(
        "uploads" => {
          "sepa_direct_debit" => {
            "mode" => "order_type",
            "order_type" => "CDD"
          }
        }))

    assert_not_predicate connection, :valid?
    assert_includes connection.errors[:settings], "must include a complete BTU SEPA direct debit upload configuration"
  end

  test "rejects XML-container settings for raw SEPA direct debit uploads" do
    connection = BankConnection.new(
      provider: "ebics",
      active: true,
      state: "ready",
      credentials: ebics_credentials,
      settings: h005_settings.deep_merge(
        "uploads" => {
          "sepa_direct_debit" => {
            "mode" => "btf",
            "schema" => "pain.008.001.08",
            "btf" => Billing::EBICS::Btf::Presets.sepa_direct_debit_upload(
              scope: "DE",
              container: "XML",
              version: nil)
          }
        }))

    assert_not_predicate connection, :valid?
    assert_includes connection.errors[:settings], "must use a non-container BTU service for SEPA direct debit uploads"
    assert_not connection.sepa_direct_debit_upload?
  end

  test "accepts the versionless non-container MULTIVIA BTU tuple with an explicit supported schema" do
    connection = BankConnection.new(
      provider: "ebics",
      active: true,
      state: "ready",
      credentials: ebics_credentials,
      settings: h005_settings.deep_merge(
        "uploads" => {
          "sepa_direct_debit" => {
            "mode" => "btf",
            "schema" => "pain.008.001.08",
            "btf" => Billing::EBICS::Btf::Presets.sepa_direct_debit_upload(
              service_option: "COR",
              version: nil)
          }
        }))

    assert_predicate connection, :valid?
  end

  test "rejects a versionless BTU tuple without an explicit supported schema" do
    connection = BankConnection.new(
      provider: "ebics",
      active: true,
      state: "ready",
      credentials: ebics_credentials,
      settings: h005_settings.deep_merge(
        "uploads" => {
          "sepa_direct_debit" => {
            "mode" => "btf",
            "btf" => Billing::EBICS::Btf::Presets.sepa_direct_debit_upload(
              service_option: "COR",
              version: nil)
          }
        }))

    assert_not_predicate connection, :valid?
    assert_includes connection.errors[:settings], "must use an explicit supported PAIN.008 schema without a BTU version"
  end

  test "rejects active EBICS connections with unreadable key material" do
    connection = BankConnection.new(
      provider: "ebics",
      active: true,
      state: "ready",
      credentials: ebics_credentials.merge("keys" => "invalid-key-material"),
      settings: h005_settings)

    assert_not_predicate connection, :valid?
    assert_includes connection.errors[:credentials], "must contain valid EBICS key material"
  end

  test "requires active EBICS connections to hold private participant and public configured bank keys" do
    key_material = synthetic_ebics_key_material
    missing_bank_key = BankConnection.new(
      provider: "ebics",
      active: true,
      state: "ready",
      credentials: synthetic_ebics_credentials(key_material: key_material.except("HOSTID.E002")),
      settings: h005_settings)
    private_bank_key = BankConnection.new(
      provider: "ebics",
      active: true,
      state: "ready",
      credentials: synthetic_ebics_credentials(key_material: key_material.merge("HOSTID.X002" => cached_rsa_key(2048, :alt_bank_x))),
      settings: h005_settings)
    participant_key = cached_rsa_key(2048, :a006)
    public_participant_key = BankConnection.new(
      provider: "ebics",
      active: true,
      state: "ready",
      credentials: synthetic_ebics_credentials(key_material: key_material.merge("A006" => OpenSSL::PKey::RSA.new(participant_key.public_to_pem))),
      settings: h005_settings)

    assert_not_predicate missing_bank_key, :valid?
    assert_includes missing_bank_key.errors[:credentials], "must contain bank public keys X002 and E002 for the configured host"
    assert_not_predicate private_bank_key, :valid?
    assert_includes private_bank_key.errors[:credentials], "must contain public bank keys X002 and E002"
    assert_not_predicate public_participant_key, :valid?
    assert_includes public_participant_key.errors[:credentials], "must contain private participant keys A006, X002, and E002"
  end

  test "database prevents activating a connection that is not ready" do
    connection = BankConnection.create!(
      provider: "mock",
      active: false,
      state: "draft",
      credentials: { password: "secret" })

    assert_raises ActiveRecord::StatementInvalid do
      connection.update_columns(active: true)
    end
  end

  test "database prevents multiple in-progress EBICS onboarding rows" do
    BankConnection.create!(
      provider: "ebics",
      active: false,
      state: "initializing",
      credentials: {})
    connection = BankConnection.new(
      provider: "ebics",
      active: false,
      state: "waiting_for_bank",
      credentials: {})

    assert_raises ActiveRecord::RecordNotUnique do
      connection.save!(validate: false)
    end
  end

  test "allows only one active connection" do
    BankConnection.create!(
      provider: "mock",
      active: true,
      state: "ready",
      credentials: { password: "secret" })

    connection = BankConnection.new(
      provider: "bunq",
      active: true,
      state: "ready",
      credentials: { api_key: "secret" })

    assert_not connection.valid?
    assert_includes connection.errors[:active], "is already used by another bank connection"
  end

  test "triggers no-data warning after 7-day grace period and notifies once until recovery" do
    admin = admins(:super)
    travel_to Time.zone.local(2026, 7, 1, 10, 0) do
      connection = BankConnection.create!(
        provider: "ebics",
        active: true,
        state: "ready",
        health_status: "healthy",
        credentials: ebics_credentials,
        settings: h005_settings,
        status_details: {
          "onboarding" => {
            "state" => "finalized",
            "finalized_at" => Time.current.iso8601,
            "initiated_by_admin_id" => admin.id,
            "initiated_by_admin_email" => admin.email
          }
        })
      operation = Billing::EBICS::Operation.btf(
        Billing::EBICS::Btf::Presets.camt053(service_name: "EOP", scope: "DE"))

      travel 6.days
      assert_no_enqueued_emails do
        connection.mark_no_data!(operation: operation)
      end
      connection.reload
      assert_equal "healthy", connection.health_status
      assert_not connection.ebics_no_data_warning?

      travel 2.days
      assert_difference -> { AdminMailer.deliveries.size }, 1 do
        perform_enqueued_jobs { connection.mark_no_data!(operation: operation) }
      end
      mail = AdminMailer.deliveries.last
      assert_equal [ admin.email ], mail.to
      assert_equal "admin-ebics-no-data-warning", mail.tag
      connection.reload
      assert_equal "warning", connection.health_status
      assert connection.ebics_no_data_warning?
      assert_equal "warning", connection.effective_health_status
      assert_equal "no_data", connection.status_details.dig("no_data_warning", "reason")

      # Subsequent no-data fetches keep the warning without sending daily emails
      travel 1.day
      assert_no_enqueued_emails do
        connection.mark_no_data!(operation: operation)
      end

      # Healthy capabilities check does not clear an active no-data warning
      assert_no_enqueued_emails do
        connection.mark_capabilities_checked!(
          report: {
            "country_code" => "CH",
            "h005" => {
              "admin_orders" => { "HTD" => { "status" => "ok" } },
              "htd_btf_downloads" => [
                {
                  "admin_order_type" => "BTD",
                  "service" => Billing::EBICS::Btf::Presets.camt054(service_name: "REP", scope: "CH", version: "04").except("order_type")
                }
              ]
            }
          },
          status: "healthy",
          warnings: [])
      end
      assert_equal "warning", connection.reload.health_status

      # First data arrival records first_import_succeeded_at and sends recovery once
      assert_difference -> { AdminMailer.deliveries.size }, 1 do
        perform_enqueued_jobs { connection.mark_import_succeeded!(operation: operation, files_count: 1) }
      end
      mail = AdminMailer.deliveries.last
      assert_equal [ admin.email ], mail.to
      assert_equal "admin-ebics-data-recovered", mail.tag
      connection.reload
      assert_equal "healthy", connection.health_status
      assert_not connection.ebics_no_data_warning?
      first_succeeded = connection.first_import_succeeded_at
      assert first_succeeded.present?

      # Later imports keep first_import_succeeded_at and do not resend recovery
      travel 2.days
      assert_no_enqueued_emails do
        connection.mark_import_succeeded!(operation: operation, files_count: 1)
      end
      assert_equal first_succeeded, connection.reload.first_import_succeeded_at

      # Going quiet for weeks after prior data never re-triggers no-data warning
      travel 40.days
      assert_no_enqueued_emails do
        connection.mark_no_data!(operation: operation)
      end
      connection.reload
      assert_equal "healthy", connection.health_status
      assert_not connection.ebics_no_data_warning?
    end
  end

  test "triggers no-data warning immediately when camt report is missing or HTD order list is empty" do
    admin = admins(:super)
    admin.update!(notifications: [ "invoice_overpaid" ])
    connection = BankConnection.create!(
      provider: "ebics",
      active: true,
      state: "ready",
      health_status: "healthy",
      credentials: ebics_credentials,
      settings: h005_settings)

    assert_difference -> { AdminMailer.deliveries.size }, 1 do
      perform_enqueued_jobs do
        connection.mark_capabilities_checked!(
          report: {
            "country_code" => "CH",
            "h005" => {
              "admin_orders" => { "HTD" => { "status" => "ok" } },
              "htd_btf_downloads" => [],
              "haa_available_downloads" => []
            }
          },
          status: "warning",
          warnings: [ "Configured EBICS BTF operation is no longer advertised" ])
      end
    end
    mail = AdminMailer.deliveries.last
    assert_equal [ admin.email ], mail.to
    assert_equal "admin-ebics-no-data-warning", mail.tag

    connection.reload
    assert connection.ebics_payment_download_missing?
    assert connection.ebics_no_data_warning?
    assert_equal "empty_order_list", connection.ebics_no_data_warning_reason
    assert_equal "empty_order_list", connection.status_details.dig("no_data_warning", "reason")

    assert_no_enqueued_emails do
      connection.ensure_no_data_warning_notified!
    end

    # Errored HTD with an empty download list is not treated as missing reports
    errored_htd = BankConnection.new(
      provider: "ebics",
      active: true,
      state: "ready",
      settings: h005_settings,
      capabilities: {
        "h005" => {
          "admin_orders" => { "HTD" => { "status" => "error" } },
          "htd_btf_downloads" => []
        }
      })
    assert_not errored_htd.ebics_payment_download_missing?
  end

  test "healthy capabilities check after transient error still triggers no-data warning past grace" do
    travel_to Time.zone.local(2026, 7, 10, 10, 0) do
      admin = admins(:super)
      connection = BankConnection.create!(
        provider: "ebics",
        active: true,
        state: "ready",
        health_status: "errored",
        credentials: ebics_credentials,
        settings: h005_settings,
        last_no_data_at: 2.days.ago,
        status_details: {
          "onboarding" => {
            "state" => "finalized",
            "finalized_at" => 9.days.ago.iso8601,
            "initiated_by_admin_id" => admin.id,
            "initiated_by_admin_email" => admin.email
          }
        })

      assert_difference -> { AdminMailer.deliveries.size }, 1 do
        perform_enqueued_jobs do
          connection.mark_capabilities_checked!(
            report: {
              "country_code" => "CH",
              "h005" => {
                "admin_orders" => { "HTD" => { "status" => "ok" } },
                "htd_btf_downloads" => [
                  {
                    "admin_order_type" => "BTD",
                    "service" => Billing::EBICS::Btf::Presets.camt054(service_name: "REP", scope: "CH", version: "04").except("order_type")
                  }
                ]
              }
            },
            status: "healthy",
            warnings: [])
        end
      end
      mail = AdminMailer.deliveries.last
      assert_equal [ admin.email ], mail.to
      assert_equal "admin-ebics-no-data-warning", mail.tag

      connection.reload
      assert_equal "warning", connection.health_status
      assert connection.ebics_no_data_warning?
    end
  end

  test "no-data warning recipients prefer initiating admin and fall back to invoice notifications" do
    initiating = admins(:super)
    billing_admin = admins(:external)
    billing_admin.update!(notifications: [ "invoice_third_overdue_notice" ])

    with_initiator = BankConnection.new(
      provider: "ebics",
      status_details: {
        "onboarding" => {
          "initiated_by_admin_id" => initiating.id,
          "initiated_by_admin_email" => initiating.email
        }
      })
    assert_equal [ initiating ], with_initiator.no_data_warning_recipients

    without_initiator = BankConnection.new(provider: "ebics")
    assert_includes without_initiator.no_data_warning_recipients, billing_admin
    assert_not_includes without_initiator.no_data_warning_recipients, initiating

    EmailSuppression.create!(
      email: initiating.email,
      stream_id: "outbound",
      reason: "HardBounce",
      origin: "Recipient")
    assert_includes with_initiator.no_data_warning_recipients, billing_admin
    assert_not_includes with_initiator.no_data_warning_recipients, initiating
  end

  test "manual payment import stays available after activation, during warning, and 7 days after first data" do
    travel_to Time.zone.local(2026, 7, 1, 10, 0) do
      connection = BankConnection.create!(
        provider: "ebics",
        active: true,
        state: "ready",
        health_status: "healthy",
        credentials: ebics_credentials,
        settings: h005_settings,
        status_details: {
          "onboarding" => {
            "state" => "finalized",
            "finalized_at" => Time.current.iso8601
          }
        })

      # Within 30 days after activation, even when working
      assert connection.manual_payment_import_allowed?
      assert Current.org.manual_payment_import?

      connection.mark_import_succeeded!(files_count: 1)
      travel 15.days
      assert connection.manual_payment_import_allowed?

      # Past 30 days after activation and past 7 days after first data
      travel 20.days
      assert_not connection.manual_payment_import_allowed?
      assert_not Current.org.manual_payment_import?

      # Delayed first data: stays visible during warning (>30d) and for 7 days after first data
      connection.update_columns(
        last_import_succeeded_at: nil,
        last_no_data_at: Time.current,
        status_details: {
          "onboarding" => {
            "state" => "finalized",
            "finalized_at" => 40.days.ago.iso8601
          }
        })
      assert connection.ebics_no_data_warning?
      assert connection.manual_payment_import_allowed?

      connection.mark_import_succeeded!(files_count: 1)
      assert_not connection.ebics_no_data_warning?
      assert connection.manual_payment_import_allowed?

      travel 6.days
      assert connection.manual_payment_import_allowed?

      travel 2.days
      assert_not connection.manual_payment_import_allowed?

      # Re-activation after a later warning keeps manual import open for 7 days from recovery
      connection.update_columns(
        status_details: {
          "onboarding" => {
            "state" => "finalized",
            "finalized_at" => 60.days.ago.iso8601
          },
          "last_import" => {
            "first_succeeded_at" => 50.days.ago.iso8601
          },
          "no_data_warning" => {
            "notified_at" => 2.days.ago.iso8601,
            "reason" => "missing_payment_reports"
          }
        })
      connection.mark_import_succeeded!(files_count: 1)
      assert connection.manual_payment_import_allowed?

      travel 6.days
      assert connection.manual_payment_import_allowed?

      travel 2.days
      assert_not connection.manual_payment_import_allowed?
    end
  end

  test "ebics_setup_retryable? allows any submit_ini bank rejection and legacy submit_ini rows without locking HIA or timeouts" do
    retryable = BankConnection.new(
      provider: "ebics",
      active: false,
      state: "errored",
      last_error_class: "Billing::EBICS::TechnicalError",
      status_details: {
        "onboarding" => {
          "stage" => "submit_ini",
          "failure_reason" => "user_or_partner_rejected"
        }
      })
    assert_equal "user_or_partner_rejected", retryable.ebics_setup_failure_reason
    assert retryable.ebics_setup_retryable?

    legacy_ini_errored = BankConnection.new(
      provider: "ebics",
      active: false,
      state: "errored",
      last_error_class: "Billing::EBICS::TechnicalError",
      last_error_message: "EBICS onboarding failed during submit_ini",
      status_details: {
        "onboarding" => {
          "stage" => "submit_ini",
          "ini_submit_started_at" => "2026-07-05T10:00:00Z"
        }
      })
    assert_nil legacy_ini_errored.ebics_setup_failure_reason
    assert legacy_ini_errored.ebics_setup_retryable?

    other_return_code = BankConnection.new(
      provider: "ebics",
      active: false,
      state: "errored",
      last_error_class: "Billing::EBICS::TechnicalError",
      status_details: {
        "onboarding" => {
          "stage" => "submit_ini",
          "error_return_code" => "091010"
        }
      })
    assert other_return_code.ebics_setup_retryable?

    %w[Net::ReadTimeout EOFError RuntimeError].each do |error_class|
      assert_not BankConnection.new(
        provider: "ebics",
        active: false,
        state: "errored",
        last_error_class: error_class,
        status_details: {
          "onboarding" => {
            "stage" => "submit_ini",
            "ini_submit_started_at" => "2026-07-05T10:00:00Z"
          }
        }).ebics_setup_retryable?
    end

    assert_not BankConnection.new(
      provider: "ebics",
      active: false,
      state: "errored",
      status_details: {
        "onboarding" => {
          "stage" => "submit_ini",
          "failure_reason" => "user_or_partner_rejected",
          "ini_submitted_at" => "2026-07-05T10:00:00Z"
        }
      }).ebics_setup_retryable?

    assert_not BankConnection.new(
      provider: "ebics",
      active: false,
      state: "errored",
      status_details: {
        "onboarding" => {
          "stage" => "submit_hia",
          "ini_submitted_at" => "2026-07-05T10:00:00Z"
        }
      }).ebics_setup_retryable?

    assert_not BankConnection.new(
      provider: "ebics",
      active: false,
      state: "waiting_for_bank",
      status_details: {
        "onboarding" => {
          "stage" => "submit_ini",
          "failure_reason" => "user_or_partner_rejected"
        }
      }).ebics_setup_retryable?
  end

  test "payment_import_failing? tracks errored, no-data warning, and post-error recovery" do
    travel_to Time.zone.local(2026, 7, 15, 4, 0, 0) do
      connection = BankConnection.create!(
        provider: "ebics",
        active: true,
        state: "ready",
        health_status: "healthy",
        credentials: ebics_credentials,
        settings: h005_settings,
        last_import_succeeded_at: 1.day.ago)
      assert_not connection.payment_import_failing?

      # Capability warning (e.g. new BTF version) does not mark payment imports as failing
      connection.mark_capabilities_checked!(
        report: { "country_code" => "CH", "h005" => {} },
        status: "warning",
        warnings: [ "New EBICS BTF message version advertised" ])
      assert_not connection.payment_import_failing?

      # Lasting error pauses payment-dependent automation
      connection.mark_error!(StandardError.new("bank error"), operation_kind: "payment_download")
      assert connection.payment_import_failing?

      # Upload or capabilities check resetting health_status to healthy does not clear the pause
      # until a payment import completes after the error
      travel 15.minutes
      connection.mark_upload_succeeded!(invoice_id: 1, order_id: "N001")
      assert_equal "healthy", connection.health_status
      assert connection.payment_import_failing?

      travel 15.minutes
      connection.mark_capabilities_checked!(
        report: { "country_code" => "CH", "h005" => {} },
        status: "healthy")
      assert_equal "healthy", connection.health_status
      assert connection.payment_import_failing?

      # Completing a payment import clears the pause
      travel 1.day
      connection.mark_import_succeeded!(files_count: 1)
      assert_not connection.payment_import_failing?

      # mark_no_data! after an error also clears the pause when data was previously received
      connection.mark_error!(StandardError.new("bank error"), operation_kind: "payment_download")
      assert connection.payment_import_failing?

      travel 1.day
      connection.mark_no_data!
      assert_not connection.payment_import_failing?
    end
  end

  test "payment_import_failing? is true during ebics_no_data_warning? and false within grace period" do
    travel_to Time.zone.local(2026, 7, 15, 4, 0, 0) do
      connection = BankConnection.create!(
        provider: "ebics",
        active: true,
        state: "ready",
        health_status: "healthy",
        credentials: ebics_credentials,
        settings: h005_settings,
        last_no_data_at: 1.hour.ago,
        status_details: {
          "onboarding" => {
            "state" => "finalized",
            "finalized_at" => 3.days.ago.iso8601
          }
        })
      assert_not connection.ebics_no_data_warning?
      assert_not connection.payment_import_failing?

      travel 5.days
      assert connection.ebics_no_data_warning?
      assert connection.payment_import_failing?

      connection.mark_import_succeeded!(files_count: 1)
      assert_not connection.ebics_no_data_warning?
      assert_not connection.payment_import_failing?
    end
  end

  test "ebics_capabilities_check_due? stays weekly when healthy and retries daily when warning or failed" do
    connection = BankConnection.create!(
      provider: "ebics",
      active: true,
      state: "ready",
      health_status: "healthy",
      credentials: ebics_credentials,
      settings: h005_settings)

    # Never checked yet -> due immediately
    assert connection.ebics_capabilities_recheck_needed?
    assert connection.ebics_capabilities_check_due?(now: Time.zone.local(2026, 7, 6, 5, 0))

    # Healthy check on Sunday -> not due again same Sunday or Mon-Sat, due next Sunday
    travel_to Time.zone.local(2026, 7, 5, 5, 0) do
      connection.mark_capabilities_checked!(report: { "country_code" => "CH", "h005" => {} }, status: "healthy")
    end
    assert_not connection.ebics_capabilities_recheck_needed?
    assert_not connection.ebics_capabilities_check_due?(now: Time.zone.local(2026, 7, 5, 5, 10))
    assert_not connection.ebics_capabilities_check_due?(now: Time.zone.local(2026, 7, 6, 5, 0))
    assert_not connection.ebics_capabilities_check_due?(now: Time.zone.local(2026, 7, 11, 5, 0))
    assert connection.ebics_capabilities_check_due?(now: Time.zone.local(2026, 7, 12, 5, 0))

    # Warning check -> due daily even if a subsequent import resets health_status to healthy
    travel_to Time.zone.local(2026, 7, 12, 5, 0) do
      connection.mark_capabilities_checked!(
        report: { "country_code" => "CH", "h005" => {} },
        status: "warning",
        warnings: [ "EBICS capabilities admin-order check failed" ])
    end
    connection.mark_import_succeeded!(files_count: 1)
    assert_equal "healthy", connection.health_status
    assert connection.ebics_capabilities_recheck_needed?
    assert connection.ebics_capabilities_check_due?(now: Time.zone.local(2026, 7, 13, 5, 0))

    # Failed capabilities check -> records failed status and stays due daily
    travel_to Time.zone.local(2026, 7, 13, 5, 0) do
      connection.mark_error!(RuntimeError.new("timeout"), operation_kind: "capabilities_check")
    end
    assert_equal "failed", connection.status_details.dig("last_capabilities_check", "status")
    assert connection.ebics_capabilities_recheck_needed?
    assert connection.ebics_capabilities_check_due?(now: Time.zone.local(2026, 7, 14, 5, 0))

    # Clean check clears failure and returns to weekly
    travel_to Time.zone.local(2026, 7, 14, 5, 0) do
      connection.mark_capabilities_checked!(report: { "country_code" => "CH", "h005" => {} }, status: "healthy")
    end
    assert_not connection.ebics_capabilities_recheck_needed?
    assert_not connection.ebics_capabilities_check_due?(now: Time.zone.local(2026, 7, 15, 5, 0))
    assert connection.ebics_capabilities_check_due?(now: Time.zone.local(2026, 7, 19, 5, 0))
  end

  private

  def h005_settings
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

  def sepa_direct_debit_upload_settings(version: nil)
    {
      "uploads" => {
        "sepa_direct_debit" => {
          "mode" => "btf",
          "schema" => "pain.008.001.08",
          "btf" => Billing::EBICS::Btf::Presets.sepa_direct_debit_upload(version: version)
        }
      }
    }
  end

  def sepa_direct_debit_upload_capabilities(version: nil)
    {
      "h005" => {
        "htd_btf_uploads" => [
          {
            "admin_order_type" => "BTU",
            "service" => Billing::EBICS::Btf::Presets
              .sepa_direct_debit_upload(version: version)
              .except("order_type", "signature_flag")
          }
        ]
      }
    }
  end

  def ebics_credentials
    @ebics_credentials ||= synthetic_ebics_credentials(
      user_id: "PARTICIPANTID",
      partner_id: "CLIENTID")
  end
end
