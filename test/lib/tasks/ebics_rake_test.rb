# frozen_string_literal: true

require "test_helper"
require "json"
require "rake"

class EbicsRakeTest < ActiveSupport::TestCase
  TASK_METHODS = {
    "ebics:onboarding:status" => :onboarding_status,
    "ebics:onboarding:initialize" => :onboarding_initialize,
    "ebics:onboarding:letter" => :onboarding_letter,
    "ebics:onboarding:submit_ini" => :onboarding_submit_ini,
    "ebics:onboarding:submit_hia" => :onboarding_submit_hia,
    "ebics:onboarding:finalize" => :onboarding_finalize,
    "ebics:sepa_direct_debit:confirm_not_accepted" => :sepa_direct_debit_confirm_not_accepted,
    "ebics:key_rotation:readiness" => :key_rotation_readiness,
    "ebics:key_rotation:prepare" => :key_rotation_prepare,
    "ebics:key_rotation:validate" => :key_rotation_validate,
    "ebics:key_rotation:build" => :key_rotation_validate,
    "ebics:key_rotation:submit" => :key_rotation_submit,
    "ebics:key_rotation:verify" => :key_rotation_verify,
    "ebics:key_rotation:promote" => :key_rotation_promote,
    "ebics:key_rotation:perform" => :key_rotation_perform,
    "ebics:key_rotation:discard_pending" => :key_rotation_discard_pending,
    "ebics:key_rotation:purge_previous" => :key_rotation_purge_previous,
    "ebics:key_rotation:batch:plan" => :key_rotation_batch_plan,
    "ebics:key_rotation:batch:prepare" => :key_rotation_batch_prepare,
    "ebics:key_rotation:batch:perform" => :key_rotation_batch_perform,
    "ebics:readiness" => :readiness,
    "ebics:monitor" => :monitor,
    "ebics:capabilities" => :capabilities,
    "ebics:btf_download" => :btf_download
  }.freeze

  setup do
    Rails.application.load_tasks unless Rake::Task.task_defined?("ebics:readiness")
    BankConnection.delete_all
  end

  test "all ebics tasks delegate to TaskRunner and format JSON or abort on UnsupportedOperation" do
    TASK_METHODS.each do |task_name, method_name|
      runner = Object.new
      runner.define_singleton_method(method_name) { { "task" => task_name } }

      Billing::EBICS::TaskRunner.stub(:new, runner) do
        out, = capture_io { invoke_task(task_name) }
        assert_equal({ "task" => task_name }, JSON.parse(out))
      end
    end

    failing_runner = Object.new
    failing_runner.define_singleton_method(:readiness) do
      raise Billing::EBICS::UnsupportedOperation, "guard failed"
    end

    Billing::EBICS::TaskRunner.stub(:new, failing_runner) do
      _out, err = capture_io do
        assert_raises(SystemExit) { invoke_task("ebics:readiness") }
      end
      assert_includes err, "guard failed"
    end
  end

  test "onboarding tasks enforce CONFIRM and endpoint guards and wire to Onboarding" do
    org(country_code: "CH")
    BankConnection.create!(provider: "ebics", name: "HOSTID", state: "initializing")

    with_env("TENANT" => "acme", "CONFIRM" => nil) do
      assert_raises(SystemExit) { capture_io { invoke_task("ebics:onboarding:initialize") } }
    end
    with_env("TENANT" => "acme", "CONFIRM" => "true", "URL" => nil) do
      assert_raises(SystemExit) { capture_io { invoke_task("ebics:onboarding:initialize") } }
    end

    %w[submit_ini submit_hia finalize].each do |task_name|
      with_env("TENANT" => "acme", "CONFIRM" => nil) do
        assert_raises(SystemExit) { capture_io { invoke_task("ebics:onboarding:#{task_name}") } }
      end
    end

    onboarding = Object.new
    onboarding.define_singleton_method(:status) { { "tenant" => "acme", "state" => "initialized" } }
    onboarding.define_singleton_method(:initialize_connection!) do |url:, host_id:, client_id:, participant_id:, name:, target_bits:|
      { "initialized" => true, "client_id" => client_id, "participant_id" => participant_id, "target_bits" => target_bits }
    end
    onboarding.define_singleton_method(:submit_ini!) { { "task" => "submit_ini" } }
    onboarding.define_singleton_method(:submit_hia!) { { "task" => "submit_hia" } }
    onboarding.define_singleton_method(:finalize!) { { "task" => "finalize" } }

    Billing::EBICS::Onboarding.stub(:new, ->(connection: nil) { onboarding }) do
      with_env("TENANT" => "acme") do
        out, = capture_io { invoke_task("ebics:onboarding:status") }
        assert_equal "initialized", JSON.parse(out).fetch("state")
      end

      with_env("TENANT" => "acme", "CONFIRM" => "true", "URL" => "https://ebics.example.test", "HOST_ID" => "HOSTID", "CLIENT_ID" => "CLIENTID", "PARTICIPANT_ID" => "PARTICIPANTID") do
        out, = capture_io { invoke_task("ebics:onboarding:initialize") }
        assert_equal({ "initialized" => true, "client_id" => "CLIENTID", "participant_id" => "PARTICIPANTID", "target_bits" => 4096 }, JSON.parse(out))
      end

      %w[submit_ini submit_hia finalize].each do |task_name|
        with_env("TENANT" => "acme", "CONFIRM" => "true") do
          out, = capture_io { invoke_task("ebics:onboarding:#{task_name}") }
          assert_equal task_name, JSON.parse(out).fetch("task")
        end
      end
    end
  end

  test "sepa_direct_debit:confirm_not_accepted requires confirmation flags and unlocks retry" do
    invoice = invoices(:annual_fee)
    invoice.update_columns(
      sepa_direct_debit_submission_state: "uncertain",
      sepa_direct_debit_submission_attempted_at: Time.current,
      sepa_direct_debit_pain_message_id: "CSAADMIN/uncertain-attempt",
      sepa_direct_debit_pain_payload_sha256: "a" * 64)

    with_env("TENANT" => "acme", "INVOICE_ID" => invoice.id.to_s, "CONFIRM" => nil) do
      assert_raises(SystemExit) { capture_io { invoke_task("ebics:sepa_direct_debit:confirm_not_accepted") } }
    end

    with_env("TENANT" => "acme", "INVOICE_ID" => invoice.id.to_s, "CONFIRM" => "true", "BANK_CONFIRMED_NOT_ACCEPTED" => nil) do
      assert_raises(SystemExit) { capture_io { invoke_task("ebics:sepa_direct_debit:confirm_not_accepted") } }
    end

    with_env(
      "TENANT" => "acme",
      "INVOICE_ID" => invoice.id.to_s,
      "CONFIRM" => "true",
      "BANK_CONFIRMED_NOT_ACCEPTED" => "true") do
      out, = capture_io { invoke_task("ebics:sepa_direct_debit:confirm_not_accepted") }
      json = JSON.parse(out)

      assert_equal invoice.id, json.fetch("invoice_id")
      assert_equal "failed", json.fetch("submission_state")
      assert json.fetch("payload_identity_preserved")
    end
  end

  test "key_rotation tasks enforce CONFIRM and wire to KeyRotation" do
    org(country_code: "CH")
    create_ready_ebics_connection!(name: "HOSTID")

    %w[prepare submit verify promote perform discard_pending purge_previous].each do |task_name|
      with_env("TENANT" => "acme", "CONFIRM" => nil) do
        assert_raises(SystemExit) { capture_io { invoke_task("ebics:key_rotation:#{task_name}") } }
      end
    end

    rotation = Object.new
    rotation.define_singleton_method(:readiness) { { "tenant" => "acme", "state" => "unknown" } }
    rotation.define_singleton_method(:request_build_validation) { { "status" => "ok" } }
    rotation.define_singleton_method(:prepare_pending!) { { "task" => "prepare" } }
    rotation.define_singleton_method(:submit_pending!) { { "task" => "submit" } }
    rotation.define_singleton_method(:verify_pending!) { { "task" => "verify" } }
    rotation.define_singleton_method(:promote_pending!) { { "task" => "promote" } }
    rotation.define_singleton_method(:perform!) { { "task" => "perform" } }
    rotation.define_singleton_method(:discard_pending!) { |reason:| { "task" => "discard_pending", "reason" => reason } }
    rotation.define_singleton_method(:purge_previous!) { |reason:| { "task" => "purge_previous", "reason" => reason } }

    Billing::EBICS::KeyRotation.stub(:new, ->(tenant:, connection: nil) { rotation }) do
      with_env("TENANT" => "acme") do
        out, = capture_io { invoke_task("ebics:key_rotation:readiness") }
        assert_equal({ "unknown" => 1 }, JSON.parse(out).fetch("summary"))

        out, = capture_io { invoke_task("ebics:key_rotation:validate") }
        assert_equal "ok", JSON.parse(out).fetch("status")
      end

      %w[prepare submit verify promote perform discard_pending purge_previous].each do |task_name|
        with_env("TENANT" => "acme", "CONFIRM" => "true") do
          out, = capture_io { invoke_task("ebics:key_rotation:#{task_name}") }
          assert_equal task_name, JSON.parse(out).fetch("task")
        end
      end
    end
  end

  test "key_rotation batch tasks enforce selection and confirmation and forward filters" do
    with_env("TENANTS" => nil, "PROVIDER" => nil, "ALL" => nil, "CONFIRM" => "true") do
      assert_raises(SystemExit) { capture_io { invoke_task("ebics:key_rotation:batch:prepare") } }
    end
    with_env("TENANTS" => "acme", "PROVIDER" => nil, "ALL" => nil, "CONFIRM" => nil) do
      assert_raises(SystemExit) { capture_io { invoke_task("ebics:key_rotation:batch:prepare") } }
    end

    [
      { "TENANT" => nil, "TENANTS" => nil, "PROVIDER" => nil, "ALL" => nil, "CONFIRM" => "true" },
      { "TENANT" => nil, "TENANTS" => "acme", "PROVIDER" => nil, "ALL" => nil, "CONFIRM" => "true" },
      { "TENANT" => nil, "TENANTS" => nil, "PROVIDER" => "RAIFCHEC", "ALL" => nil, "CONFIRM" => "true" },
      { "TENANT" => nil, "TENANTS" => nil, "PROVIDER" => nil, "ALL" => "true", "CONFIRM" => "true" },
      { "TENANT" => "acme", "TENANTS" => nil, "PROVIDER" => nil, "ALL" => nil, "CONFIRM" => nil }
    ].each do |env|
      with_env(env) do
        assert_raises(SystemExit) { capture_io { invoke_task("ebics:key_rotation:batch:perform") } }
      end
    end

    calls = []
    batch_factory = ->(tenant_names:, provider:, all:, verify_payments:) {
      calls << { tenant_names: tenant_names, provider: provider, all: all, verify_payments: verify_payments }
      Object.new.tap do |batch|
        batch.define_singleton_method(:plan) { { "action" => "plan" } }
        batch.define_singleton_method(:prepare!) { { "action" => "prepare" } }
        batch.define_singleton_method(:perform!) { { "action" => "perform" } }
      end
    }

    Billing::EBICS::KeyRotationBatch.stub(:new, batch_factory) do
      with_env("TENANTS" => "acme, beta", "PROVIDER" => "RAIFCHEC", "ALL" => "true", "VERIFY_PAYMENTS" => "true", "CONFIRM" => nil) do
        out, = capture_io { invoke_task("ebics:key_rotation:batch:plan") }
        assert_equal "plan", JSON.parse(out).fetch("action")
      end

      with_env("TENANTS" => nil, "PROVIDER" => "RAIFCHEC", "ALL" => nil, "VERIFY_PAYMENTS" => "true", "CONFIRM" => "true") do
        out, = capture_io { invoke_task("ebics:key_rotation:batch:prepare") }
        assert_equal "prepare", JSON.parse(out).fetch("action")
      end

      with_env("TENANT" => "acme", "TENANTS" => nil, "PROVIDER" => nil, "ALL" => nil, "VERIFY_PAYMENTS" => "true", "CONFIRM" => "true") do
        out, = capture_io { invoke_task("ebics:key_rotation:batch:perform") }
        assert_equal "perform", JSON.parse(out).fetch("action")
      end
    end

    assert_equal [
      { tenant_names: %w[acme beta], provider: "RAIFCHEC", all: true, verify_payments: true },
      { tenant_names: [], provider: "RAIFCHEC", all: false, verify_payments: true },
      { tenant_names: %w[acme], provider: nil, all: false, verify_payments: true }
    ], calls
  end

  test "readiness, monitor, capabilities, and btf_download wire to EBICS reporting and client classes" do
    org(country_code: "DE")
    connection = create_ready_ebics_connection!(name: "MULTIVIA")

    with_env("TENANT" => "acme") do
      Billing::EBICS::ReadinessReport.stub(:new, ->(tenant:) { Struct.new(:to_h).new({ "tenant" => tenant }) }) do
        out, = capture_io { invoke_task("ebics:readiness") }
        assert_equal [ { "tenant" => "acme" } ], JSON.parse(out).fetch("results")
      end

      monitor = Object.new
      monitor.define_singleton_method(:check!) do
        connection.mark_capabilities_checked!(report: { "country_code" => "DE", "h005" => {} }, status: "healthy", warnings: [])
      end
      Billing::EBICS::CapabilitiesMonitor.stub(:new, ->(connection:) { monitor }) do
        out, = capture_io { invoke_task("ebics:monitor") }
        json = JSON.parse(out)
        assert_equal({ "healthy" => 1 }, json.fetch("summary"))
        assert_equal "MULTIVIA", json.dig("results", 0, "bank")
        assert_equal "healthy", json.dig("results", 0, "health_status")
      end

      Billing::EBICS::CapabilitiesReport.stub(:new, ->(tenant:, connection:) { Struct.new(:to_h).new({ "tenant" => tenant, "bank" => connection.name }) }) do
        out, = capture_io { invoke_task("ebics:capabilities") }
        assert_equal({ "tenant" => "acme", "bank" => "MULTIVIA" }, JSON.parse(out))
      end
    end

    btf_client = Object.new
    btf_client.define_singleton_method(:test_download) do |operation, from:, to:, acknowledge:|
      Struct.new(:to_h).new({
        "status" => "data_available_not_acknowledged",
        "from" => from,
        "to" => to,
        "acknowledge" => acknowledge,
        "order_type" => operation.order_type
      })
    end

    with_env("TENANT" => "acme", "FROM" => "2026-06-01", "TO" => "2026-06-02", "ACK" => "false") do
      Billing::EBICS::BtfClient.stub(:new, ->(_credentials) { btf_client }) do
        out, = capture_io { invoke_task("ebics:btf_download") }
        json = JSON.parse(out)

        assert_equal "acme", json.fetch("tenant")
        assert_equal "BTD", json.dig("operation", "order_type")
        assert_equal "camt.053", json.dig("operation", "message_name")
        assert_equal "DE", json.dig("operation", "scope")
        assert_not json.fetch("acknowledge_requested")
        assert_equal "data_available_not_acknowledged", json.dig("result", "status")
      end
    end
  end

  private

  def invoke_task(name)
    Rake::Task[name].reenable
    Rake::Task[name].invoke
  end

  def create_ready_ebics_connection!(name:)
    BankConnection.create!(
      provider: "ebics",
      name: name,
      active: true,
      state: "ready",
      credentials: synthetic_ebics_credentials(user_id: "PARTICIPANTID", partner_id: "CLIENTID"),
      settings: {
        "protocol" => "H005",
        "downloads" => {
          "payments" => {
            "mode" => "btf",
            "btf" => Billing::EBICS::Btf::Presets.camt053(service_name: "EOP", scope: "DE")
          }
        }
      })
  end
end
