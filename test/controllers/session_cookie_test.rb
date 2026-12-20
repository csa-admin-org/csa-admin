# frozen_string_literal: true

require "test_helper"

class SessionTrackingProbeController < ApplicationController
  skip_before_action :set_locale

  def swap
    current_session
    sign_in_session(Session.find(params[:id]))
    render plain: Current.session.id.to_s
  end

  def clear
    Current.session = Session.find(params[:id])
    delete_session_cookie
    render plain: Current.session.inspect
  end

  def outside_read
    result = with_tenant_outside { current_session }
    render plain: result.inspect
  end

  def outside_sign_in
    session = Session.find(params[:id])
    with_tenant_outside { sign_in_session(session) }
  rescue RuntimeError => e
    render plain: "#{e.message}|#{Current.session.inspect}"
  end

  private

  def with_tenant_outside
    previous = Thread.current[:current_tenant]
    Thread.current[:current_tenant] = nil
    yield
  ensure
    Thread.current[:current_tenant] = previous
  end
end

class SessionTrackingTest < ActionController::TestCase
  tests SessionTrackingProbeController

  setup do
    @routes = ActionDispatch::Routing::RouteSet.new
    @routes.draw do
      get "session_tracking_probe/:id", to: "session_tracking_probe#swap"
      get "session_tracking_probe/:id/clear", to: "session_tracking_probe#clear"
      get "session_tracking_probe/outside/read", to: "session_tracking_probe#outside_read"
      get "session_tracking_probe/:id/outside_sign_in", to: "session_tracking_probe#outside_sign_in"
    end
  end

  test "sign in replaces stale current session in the same request" do
    stale_session = create_session(members(:jane), redeemed_at: Time.current)
    replacement_session = create_session(members(:john), redeemed_at: Time.current)
    cookies.encrypted[:session_id] = "#{Tenant.current}:#{stale_session.token}"

    get :swap, params: { id: replacement_session.id }

    assert_response :success
    assert_equal replacement_session.id.to_s, response.body
  end

  test "sign in rejects an unredeemed session" do
    unredeemed_session = create_session(members(:john), redeemed_at: nil)

    error = assert_raises(ArgumentError) do
      get :swap, params: { id: unredeemed_session.id }
    end
    assert_equal "Cannot sign in an unredeemed session", error.message
  end

  test "deleting session cookie clears current session in the same request" do
    session = create_session(members(:john), redeemed_at: Time.current)

    get :clear, params: { id: session.id }

    assert_response :success
    assert_equal "nil", response.body
  end

  test "current_session returns nil without clearing cookie outside a tenant" do
    session = create_session(members(:john), redeemed_at: Time.current)
    cookies.encrypted[:session_id] = "acme:#{session.token}"

    get :outside_read

    assert_response :success
    assert_equal "nil", response.body
    assert_nil Array(response.headers["Set-Cookie"]).find { |c| c.start_with?("session_id=") }
  end

  test "sign_in_session does not set Current.session when issuing outside a tenant fails" do
    session = create_session(members(:john), redeemed_at: Time.current)

    get :outside_sign_in, params: { id: session.id }

    assert_response :success
    assert_equal "Cannot issue session cookie outside tenant context|nil", response.body
  end
end

class SessionCookieTest < ActionDispatch::IntegrationTest
  test "admin login writes auth cookie with explicit policy" do
    host! "admin.acme.test"
    session = create_admin_session(admins(:ultra))

    get "/sessions/#{session.generate_token_for(:redeem)}"

    assert_session_cookie(session)
    assert_equal "acme:#{session.token}", decrypt_session_cookie
  end

  test "admin-originated member login writes auth cookie with explicit policy" do
    host! "members.acme.test"
    session = create_admin_originated_member_session(admins(:ultra), members(:john))

    get "/sessions/#{session.generate_token_for(:redeem)}"

    assert_session_cookie(session)
  end

  test "admin magic-link redeem response does not allow referrers" do
    host! "admin.acme.test"
    session = create_admin_session(admins(:ultra))

    get "/sessions/#{session.generate_token_for(:redeem)}"

    assert_redirected_to root_path
    assert_no_referrer_policy
  end

  test "member magic-link redeem response does not allow referrers" do
    host! "members.acme.test"
    session = create_member_session(members(:john))

    get "/sessions/#{session.generate_token_for(:redeem)}"

    assert_redirected_to members_member_path
    assert_no_referrer_policy
  end

  test "head request does not redeem admin magic-link" do
    host! "admin.acme.test"
    session = create_admin_session(admins(:ultra))

    head "/sessions/#{session.generate_token_for(:redeem)}"

    assert_response :success
    assert_nil session.reload.redeemed_at
    assert_nil session_cookie_header
  end

  test "head request does not redeem member magic-link" do
    host! "members.acme.test"
    session = create_member_session(members(:john))

    head "/sessions/#{session.generate_token_for(:redeem)}"

    assert_response :success
    assert_nil session.reload.redeemed_at
    assert_nil session_cookie_header
  end

  test "admin magic-link can be reused after get without following redirect" do
    host! "admin.acme.test"
    session = create_admin_session(admins(:ultra))
    token = session.generate_token_for(:redeem)

    get "/sessions/#{token}"

    assert_redirected_to root_path
    assert_predicate session.reload, :redeemed_at?
    assert_nil session.last_used_at

    get "/sessions/#{token}"

    assert_redirected_to root_path
    assert_nil session.reload.last_used_at

    follow_redirect!
    assert_predicate session.reload, :last_used_at?

    get "/sessions/#{token}"

    assert_redirected_to login_path
  end

  test "member magic-link can be reused after get without following redirect" do
    host! "members.acme.test"
    session = create_member_session(members(:john))
    token = session.generate_token_for(:redeem)

    get "/sessions/#{token}"

    assert_redirected_to members_member_path
    assert_predicate session.reload, :redeemed_at?
    assert_nil session.last_used_at

    get "/sessions/#{token}"

    assert_redirected_to members_member_path
    assert_nil session.reload.last_used_at

    follow_redirect!
    assert_predicate session.reload, :last_used_at?

    get "/sessions/#{token}"

    assert_redirected_to members_login_path
  end

  test "expired admin session does not redirect away from login page" do
    host! "admin.acme.test"
    session = create_admin_session(admins(:ultra))

    get "/sessions/#{session.generate_token_for(:redeem)}"
    expire_session(session)
    get login_path

    assert_response :success
    assert_select "title", text: /#{Regexp.escape(I18n.t("sessions.new.title"))}/
    assert_select "form[action=?]", sessions_path
  end

  test "member login stays on the form when already signed in" do
    host! "members.acme.test"
    session = create_member_session(members(:john))

    get "/sessions/#{session.generate_token_for(:redeem)}"
    follow_redirect!
    get members_login_path

    assert_response :success
    assert_equal I18n.t("members.sessions.flash.other_account"), flash[:alert]
    assert_select ".session-logout a.btn[href=?]", members_member_path,
      text: I18n.t("members.sessions.new.back_to_account")
    assert_select ".session-logout button.btn", text: I18n.t("layouts.members.header.logout")
    assert_select "form[action=?]", members_sessions_path, false
    assert_select ".session-lede", count: 0
    assert_no_match %r{webcal:}, response.body
    assert_select ".member-footer .is-signed-in", false
  end

  test "invalid login token flash is kept when already signed in" do
    host! "members.acme.test"
    session = create_member_session(members(:john))
    get "/sessions/#{session.generate_token_for(:redeem)}"
    follow_redirect!

    get "/sessions/not-a-token"

    assert_redirected_to members_login_path
    follow_redirect!
    assert_equal I18n.t("sessions.flash.invalid"), flash[:alert]
  end

  test "member login token for another account is refused until logout" do
    host! "members.acme.test"
    john_session = create_member_session(members(:john))
    get "/sessions/#{john_session.generate_token_for(:redeem)}"
    follow_redirect!

    jane_session = create_member_session(members(:jane))
    token = jane_session.generate_token_for(:redeem)
    get "/sessions/#{token}"

    assert_redirected_to members_login_path
    assert_equal I18n.t("members.sessions.flash.other_account"), flash[:alert]
    assert_nil jane_session.reload.redeemed_at
  end

  test "expired member session does not redirect away from login page" do
    host! "members.acme.test"
    session = create_member_session(members(:john))

    get "/sessions/#{session.generate_token_for(:redeem)}"
    expire_session(session)
    get members_login_path

    assert_response :success
    assert_select "form[action=?]", members_sessions_path
  end

  test "expired admin-originated member session does not redirect away from login page" do
    host! "members.acme.test"
    session = create_admin_originated_member_session(admins(:ultra), members(:john))

    get "/sessions/#{session.generate_token_for(:redeem)}"
    expire_session(session)
    get members_login_path

    assert_response :success
    assert_select "form[action=?]", members_sessions_path
  end

  test "expired admin session redirects protected pages with expired alert" do
    host! "admin.acme.test"
    session = create_admin_session(admins(:ultra))

    get "/sessions/#{session.generate_token_for(:redeem)}"
    expire_session(session)
    get root_path

    assert_redirected_to login_path
    assert_equal I18n.t("sessions.flash.expired"), flash[:alert]
  end

  test "expired member session redirects protected pages with expired alert" do
    host! "members.acme.test"
    session = create_member_session(members(:john))

    get "/sessions/#{session.generate_token_for(:redeem)}"
    expire_session(session)
    get members_member_path

    assert_redirected_to members_login_path
    assert_equal I18n.t("sessions.flash.expired"), flash[:alert]
  end

  test "development admin auto sign in does not run on members host" do
    host! "members.acme.test"

    with_development_auto_admin_sign_in do
      assert_no_admin_only_session_created { get members_login_path }
    end

    assert_response :success
  end

  test "admin-originated member login survives stale member cookie in development" do
    host! "members.acme.test"
    member = members(:john)
    stale_session = create_member_session(members(:jane))
    session = create_admin_originated_member_session(admins(:ultra), member)

    get "/sessions/#{stale_session.generate_token_for(:redeem)}"

    with_development_auto_admin_sign_in do
      assert_no_admin_only_session_created { get "/sessions/#{session.generate_token_for(:redeem)}" }
    end

    assert_redirected_to members_member_path
    assert_session_cookie(session)

    follow_redirect!
    assert_not_equal members_login_url, response.location

    get members_account_path
    assert_response :success
    assert_select "span", text: member.name
  end

  test "admin session cookie from one tenant is rejected on another tenant with the same session id" do
    shared_id = 999_001
    host! "admin.acme.test"
    acme_session = create_admin_session(admins(:ultra), id: shared_id)
    get "/sessions/#{acme_session.generate_token_for(:redeem)}"
    assert_redirected_to root_path
    replayed_cookie = session_cookie_pair

    with_beta_tenant_records(admin_session_id: shared_id) do
      host! "admin.beta.test"

      get root_path, headers: { "Cookie" => replayed_cookie }

      assert_redirected_to login_path
      assert_session_cookie_cleared
    end
  end

  test "admin session cookie from one tenant is rejected on another tenant even with a matching token" do
    shared_token = "shared_cross_tenant_admin_token_0001"
    host! "admin.acme.test"
    acme_session = create_admin_session(admins(:ultra), token: shared_token)
    get "/sessions/#{acme_session.generate_token_for(:redeem)}"
    assert_redirected_to root_path
    replayed_cookie = session_cookie_pair

    with_beta_tenant_records(admin_session_id: 999_011, token: shared_token) do
      host! "admin.beta.test"

      get root_path, headers: { "Cookie" => replayed_cookie }

      assert_redirected_to login_path
      assert_session_cookie_cleared
    end
  end

  test "member session cookie from one tenant is rejected on another tenant with the same session id" do
    shared_id = 999_002
    host! "members.acme.test"
    acme_session = create_member_session(members(:john), id: shared_id)
    get "/sessions/#{acme_session.generate_token_for(:redeem)}"
    assert_redirected_to members_member_path
    replayed_cookie = session_cookie_pair

    with_beta_tenant_records(member_session_id: shared_id) do
      host! "members.beta.test"

      get members_account_path, headers: { "Cookie" => replayed_cookie }

      assert_redirected_to members_login_path
      assert_session_cookie_cleared
    end
  end

  test "member session cookie from one tenant is rejected on another tenant even with a matching token" do
    shared_token = "shared_cross_tenant_member_token_001"
    host! "members.acme.test"
    acme_session = create_member_session(members(:john), token: shared_token)
    get "/sessions/#{acme_session.generate_token_for(:redeem)}"
    assert_redirected_to members_member_path
    replayed_cookie = session_cookie_pair

    with_beta_tenant_records(member_session_id: 999_012, token: shared_token) do
      host! "members.beta.test"

      get members_account_path, headers: { "Cookie" => replayed_cookie }

      assert_redirected_to members_login_path
      assert_session_cookie_cleared
    end
  end

  test "admin-originated member session cookie is rejected on the admin host" do
    host! "members.acme.test"
    session = create_admin_originated_member_session(admins(:ultra), members(:john))
    get "/sessions/#{session.generate_token_for(:redeem)}"
    assert_redirected_to members_member_path
    become_cookie = session_cookie_pair

    host! "admin.acme.test"
    get root_path, headers: { "Cookie" => become_cookie }

    assert_redirected_to login_path
    assert_session_cookie_cleared
  end

  test "mission control host ignores tenant session cookie with and without http basic auth" do
    host! "admin.acme.test"
    acme_session = create_admin_session(admins(:ultra))
    get "/sessions/#{acme_session.generate_token_for(:redeem)}"
    replayed_cookie = session_cookie_pair

    Tenant.disconnect
    host! "mc.acme.test"

    get mc_root_path, headers: { "Cookie" => replayed_cookie }
    assert_response :unauthorized

    credentials = ActionController::HttpAuthentication::Basic.encode_credentials("mc", "password")
    get mc_root_path, headers: { "Authorization" => credentials, "Cookie" => replayed_cookie }
    assert_response :success
    assert_nil session_cookie_header
  ensure
    Tenant.connect("acme")
  end

  test "legacy integer session cookie is rejected and cleared on admin host" do
    host! "admin.acme.test"
    session = create_admin_session(admins(:ultra), redeemed_at: Time.current)

    get root_path, headers: { "Cookie" => encrypted_cookie_pair(session.id) }

    assert_redirected_to login_path
    assert_session_cookie_cleared
  end

  test "legacy integer session cookie is rejected and cleared on members host" do
    host! "members.acme.test"
    session = create_member_session(members(:john), redeemed_at: Time.current)

    get members_account_path, headers: { "Cookie" => encrypted_cookie_pair(session.id) }

    assert_redirected_to members_login_path
    assert_session_cookie_cleared
  end

  test "legacy integer session cookie is cleared on public login page" do
    host! "admin.acme.test"
    session = create_admin_session(admins(:ultra), redeemed_at: Time.current)

    get login_path, headers: { "Cookie" => encrypted_cookie_pair(session.id) }

    assert_response :success
    assert_session_cookie_cleared
  end

  test "unredeemed session cookie is rejected and cleared on admin host" do
    host! "admin.acme.test"
    session = create_admin_session(admins(:ultra))

    get root_path, headers: { "Cookie" => encrypted_cookie_pair("acme:#{session.token}") }

    assert_redirected_to login_path
    assert_session_cookie_cleared
  end

  test "unredeemed session cookie is rejected and cleared on members host" do
    host! "members.acme.test"
    session = create_member_session(members(:john))

    get members_account_path, headers: { "Cookie" => encrypted_cookie_pair("acme:#{session.token}") }

    assert_redirected_to members_login_path
    assert_session_cookie_cleared
  end

  test "normal admin sign in and sign out revokes session and clears cookie" do
    host! "admin.acme.test"
    session = create_admin_session(admins(:ultra))

    get "/sessions/#{session.generate_token_for(:redeem)}"
    assert_redirected_to root_path
    assert_session_cookie(session)

    get root_path
    assert_response :success

    delete logout_path
    assert_redirected_to login_path
    assert_predicate session.reload, :revoked?
    assert_session_cookie_cleared

    get root_path
    assert_redirected_to login_path
  end

  test "normal member sign in and sign out revokes session and clears cookie" do
    host! "members.acme.test"
    session = create_member_session(members(:john))

    get "/sessions/#{session.generate_token_for(:redeem)}"
    assert_redirected_to members_member_path
    assert_session_cookie(session)

    get members_account_path
    assert_response :success

    delete members_logout_path
    assert_redirected_to members_login_path
    assert_predicate session.reload, :revoked?
    assert_session_cookie_cleared

    get members_account_path
    assert_redirected_to members_login_path
  end

  test "admin session creation and usage record client remote_ip behind Cloudflare, Kamal Proxy, and Thruster and ignore spoofed headers" do
    host! "admin.acme.test"
    # Cloudflare edge IP (172.70.1.5 in 172.64.0.0/13) -> Kamal Proxy (172.18.0.2) -> Thruster (127.0.0.1)
    cloudflare_env = {
      "REMOTE_ADDR" => "127.0.0.1",
      "HTTP_X_FORWARDED_FOR" => "198.51.100.99, 203.0.113.10, 172.70.1.5, 172.18.0.2",
      "HTTP_CF_CONNECTING_IP" => "203.0.113.10"
    }

    assert_difference -> { Session.admin.count }, 1 do
      post sessions_path,
        params: { session: { email: admins(:ultra).email }, "cap-token" => "test-token" },
        env: cloudflare_env
    end
    assert_redirected_to login_path

    session = Session.admin.last
    assert_equal "203.0.113.10", session.remote_addr

    get "/sessions/#{session.generate_token_for(:redeem)}", env: cloudflare_env
    assert_redirected_to root_path

    # Direct request bypassing Cloudflare with forged CF-Connecting-IP and X-Forwarded-For prefix
    direct_spoof_env = {
      "REMOTE_ADDR" => "127.0.0.1",
      "HTTP_X_FORWARDED_FOR" => "198.51.100.77, 203.0.113.42, 172.18.0.2",
      "HTTP_CF_CONNECTING_IP" => "198.51.100.77"
    }
    get root_path, env: direct_spoof_env
    assert_response :success
    assert_equal "203.0.113.42", session.reload.last_remote_addr
  end

  test "member session usage records IPv6 client remote_ip behind Cloudflare, Kamal Proxy, and Thruster" do
    host! "members.acme.test"
    session = create_member_session(members(:john))

    get "/sessions/#{session.generate_token_for(:redeem)}"
    assert_redirected_to members_member_path

    get members_account_path, env: {
      "REMOTE_ADDR" => "::1",
      "HTTP_X_FORWARDED_FOR" => "198.51.100.55, 2001:db8::1, 2a06:98c0:3600::103, 172.18.0.2",
      "HTTP_CF_CONNECTING_IP" => "2001:db8::1"
    }
    assert_response :success
    assert_equal "2001:db8::1", session.reload.last_remote_addr
  end

  test "conflicting Client-IP and X-Forwarded-For returns 400 during session creation and usage" do
    host! "admin.acme.test"
    spoof_env = {
      "REMOTE_ADDR" => "127.0.0.1",
      "HTTP_CLIENT_IP" => "198.51.100.1",
      "HTTP_X_FORWARDED_FOR" => "203.0.113.10, 172.18.0.2"
    }

    assert_no_difference -> { Session.admin.count } do
      post sessions_path,
        params: { session: { email: admins(:ultra).email }, "cap-token" => "test-token" },
        env: spoof_env
    end
    assert_response :bad_request

    session = create_admin_session(admins(:ultra))
    get "/sessions/#{session.generate_token_for(:redeem)}"
    get root_path, env: spoof_env
    assert_response :bad_request
  end

  test "development admin auto sign in redeems session and reuses it across requests" do
    host! "admin.acme.test"

    with_development_auto_admin_sign_in do
      assert_difference -> { admin_only_sessions.count }, 1 do
        get root_path
      end
      assert_response :success
      assert_predicate admin_only_sessions.last, :redeemed_at?

      assert_no_admin_only_session_created do
        get root_path
      end
      assert_response :success
    end
  end

  private

  def assert_session_cookie_cleared
    cookie = session_cookie_header
    assert cookie, "Expected Set-Cookie header to clear session_id"
    assert_match(/\Asession_id=;/, cookie)
    assert_includes cookie_attributes, "path=/"
    assert(
      cookie_attributes.include?("max-age=0") ||
        cookie_attributes.any? { |attr| attr.start_with?("expires=thu, 01 jan 1970") },
      "Expected cleared cookie to expire immediately: #{cookie}"
    )
  end

  def session_cookie_pair
    pair = session_cookie_header&.split(";")&.first
    assert pair.present?
    pair
  end

  def encrypted_cookie_pair(value)
    request = ActionDispatch::Request.new(Rails.application.env_config)
    jar = ActionDispatch::Cookies::CookieJar.build(request, {})
    jar.encrypted[SessionTracking::SESSION_COOKIE] = value
    "#{SessionTracking::SESSION_COOKIE}=#{CGI.escape(jar[SessionTracking::SESSION_COOKIE])}"
  end

  def decrypt_session_cookie
    raw_value = CGI.unescape(session_cookie_pair.delete_prefix("session_id="))
    request = ActionDispatch::Request.new(Rails.application.env_config)
    jar = ActionDispatch::Cookies::CookieJar.build(request, { "session_id" => raw_value })
    jar.encrypted[SessionTracking::SESSION_COOKIE]
  end

  def assert_session_cookie(session = nil)
    cookie = session_cookie_header

    assert cookie
    assert_includes cookie, "session_id="
    assert_includes cookie_attributes, "path=/"
    assert_includes cookie_attributes, "httponly"
    assert_includes cookie_attributes, "samesite=lax"
    # Persistent cookie: session cookies are dropped by Mobile Safari between visits.
    assert cookie_attributes.any? { |attribute| attribute.start_with?("expires=") }

    if session
      expires_attr = cookie_attributes.find { |attribute| attribute.start_with?("expires=") }
      cookie_expires = Time.httpdate(expires_attr.delete_prefix("expires="))
      assert_in_delta session.expires_at, cookie_expires, 2.seconds
    end
  end

  def assert_no_referrer_policy
    assert_equal "no-referrer", response.headers["Referrer-Policy"]
  end

  def session_cookie_header
    Array(response.headers["Set-Cookie"]).find { |cookie| cookie.start_with?("session_id=") }
  end

  def cookie_attributes
    session_cookie_header.split(";").drop(1).map { |attribute| attribute.strip.downcase }
  end

  def create_admin_session(admin, **attributes)
    Session.create!(
      admin_email: admin.email,
      remote_addr: "127.0.0.1",
      user_agent: "a browser user agent",
      **attributes)
  end

  def create_member_session(member, **attributes)
    Session.create!(
      member_email: member.emails_array.first,
      remote_addr: "127.0.0.1",
      user_agent: "a browser user agent",
      **attributes)
  end

  def with_beta_tenant_records(admin_session_id: nil, member_session_id: nil, **session_attributes)
    previous = Tenant.current
    with_connected_tenant("beta") do
      Organization.create!(
        name: "Beta",
        url: "https://www.beta.test",
        country_code: "CH",
        currency_code: "CHF",
        languages: [ "en" ],
        email: "info@beta.test",
        email_default_from: "info@beta.test",
        phone: "+41 76 449 59 38",
        creditor_name: "Beta",
        creditor_street: "Nowhere 1",
        creditor_city: "City",
        creditor_zip: "1234",
        billing_year_divisions: [ 1 ])
      permission = Permission.superadmin
      admin = Admin.create!(
        name: "Beta Admin",
        email: "admin@beta.test",
        language: "en",
        permission: permission)
      member = Member.create!(
        name: "Beta Member",
        emails: "member@beta.test",
        phones: "+41 79 123 45 67",
        state: "active",
        language: "en",
        country_code: "CH",
        street: "Nowhere 1",
        zip: "1234",
        city: "City")
      if admin_session_id
        Session.create!(
          id: admin_session_id,
          admin: admin,
          email: admin.email,
          remote_addr: "127.0.0.1",
          user_agent: "a browser user agent",
          redeemed_at: Time.current,
          **session_attributes)
      end
      if member_session_id
        Session.create!(
          id: member_session_id,
          member: member,
          email: "member@beta.test",
          remote_addr: "127.0.0.1",
          user_agent: "a browser user agent",
          redeemed_at: Time.current,
          **session_attributes)
      end
    end

    Tenant.disconnect
    yield
  ensure
    with_connected_tenant("beta") do
      Session.delete_all
      Audit.delete_all
      SearchEntry.delete_all
      Member.delete_all
      Admin.delete_all
      Permission.delete_all
      DeliveryCycle::Period.delete_all
      DeliveryCycle.delete_all
      ActionText::RichText.delete_all
      MailTemplate.delete_all
      Newsletter::Template::Block.delete_all
      Newsletter::Template.delete_all
      Organization.delete_all
    end
    Tenant.disconnect
    Tenant.connect(previous) if previous
  end

  def create_admin_originated_member_session(admin, member)
    Session.create!(
      admin: admin,
      member: member,
      email: admin.email,
      remote_addr: "127.0.0.1",
      user_agent: "a browser user agent")
  end

  def assert_no_admin_only_session_created(&block)
    assert_no_difference -> { admin_only_sessions.count }, &block
  end

  def expire_session(session)
    expiration = session.admin_originated? ? 6.hours : Session::EXPIRATION
    session.update!(created_at: expiration.ago - 1.second)
  end

  def with_development_auto_admin_sign_in
    env = { "AUTO_SIGN_IN_ADMIN_EMAIL" => admins(:ultra).email }
    with_env(env) { with_rails_env("development") { with_demo_tenant { yield } } }
  end

  def admin_only_sessions
    Session.where.not(admin_id: nil).where(member_id: nil)
  end
end
