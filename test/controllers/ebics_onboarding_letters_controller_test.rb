# frozen_string_literal: true

require "test_helper"
require "openssl"

class EbicsOnboardingLettersControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "admin.acme.test"
    BankConnection.delete_all
  end

  test "serves initialization letter PDF with no-store headers" do
    waiting_for_bank_connection
    login(admins(:ultra))

    get ebics_initialization_letter_path(locale: "fr")

    assert_response :success
    assert_equal "application/pdf", response.media_type
    assert_no_store_download_headers
    assert_not_includes response.body, "PRIVATE KEY"
  end

  test "redirects when no EBICS connection is waiting for an initialization letter" do
    login(admins(:ultra))

    get ebics_initialization_letter_path

    assert_redirected_to organization_path
    assert_equal I18n.t("ebics.initialization_letter.unavailable"), flash[:notice]
  end

  test "redirects before setup orders are submitted" do
    initialized_connection
    login(admins(:ultra))

    get ebics_initialization_letter_path

    assert_redirected_to organization_path
    assert_equal I18n.t("ebics.initialization_letter.unavailable"), flash[:notice]
  end

  test "redirects when an initializing EBICS connection has no onboarding credentials" do
    BankConnection.create!(
      provider: "ebics",
      name: "Stale EBICS setup",
      active: false,
      state: "initializing",
      health_status: "unknown")
    login(admins(:ultra))

    get ebics_initialization_letter_path

    assert_redirected_to organization_path
    assert_equal I18n.t("ebics.initialization_letter.unavailable"), flash[:notice]
  end

  test "read-only admin cannot download initialization letter" do
    waiting_for_bank_connection
    login(admins(:external))

    get ebics_initialization_letter_path

    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]
  end

  test "non-superadmin billing writer cannot download initialization letter and does not see the link" do
    waiting_for_bank_connection
    admins(:external).permission.update!(rights: { billing: :write })
    login(admins(:external))

    get organization_path

    assert_response :success
    assert_select "a[href='#{ebics_initialization_letter_path}']", count: 0

    get ebics_initialization_letter_path

    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]
  end

  private

  def login(admin)
    session = Session.create!(
      admin_email: admin.email,
      remote_addr: "127.0.0.1",
      user_agent: "Test Browser")
    get "/sessions/#{session.generate_token_for(:redeem)}"
  end

  def initialized_connection
    org(country_code: "CH")
    Billing::EBICS::Onboarding.new(
      now: Time.zone.parse("2026-07-05 10:00"),
      key_generator: ->(_bits) { cached_rsa_key(2048, :onboarding) },
      version_probe_factory: -> { SuccessfulVersionProbe.new }).initialize_connection!(
        url: "https://ebics.example.test",
        host_id: "HOSTID",
        client_id: "CLIENTID",
        participant_id: "PARTICIPANTID",
        name: "Test Bank",
        target_bits: 2048)
    BankConnection.last
  end

  def waiting_for_bank_connection
    initialized_connection.tap do |connection|
      details = connection.status_details.to_h.deep_stringify_keys
      details["onboarding"] = details.fetch("onboarding") { {} }.merge(
        "state" => "waiting_for_bank",
        "ini_submitted_at" => "2026-07-05T10:01:00Z",
        "hia_submitted_at" => "2026-07-05T10:02:00Z")
      connection.update!(state: "waiting_for_bank", status_details: details)
    end
  end

  class SuccessfulVersionProbe
    def check!(url:, host_id:) = true
  end
end
