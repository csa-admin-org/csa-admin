# frozen_string_literal: true

require "cgi"
require "uri"

module SessionsHelper
  def sign_in(owner, admin: nil, **attributes)
    session = create_user_session(owner, admin: admin, **{ redeemed_at: Time.current }.merge(attributes))
    set_session_cookie(session)
    session
  end

  def login(owner, admin: nil, **attributes)
    session = sign_in(owner, admin: admin, **attributes)
    visit "/" if !respond_to?(:cookies) && respond_to?(:page)
    session
  end

  def create_session(owner, admin: nil, **attributes)
    create_user_session(owner, admin: admin, **attributes)
  end

  def delete_session(owner)
    owner.reload.sessions.each(&:delete)
  end

  private

  def create_user_session(owner, admin: nil, **attributes)
    session = Session.new(
      remote_addr: "127.0.0.1",
      user_agent: "a browser user agent")
    case owner
    when Member
      if admin
        session.admin = admin
        session.member = owner
        session.email = admin.email
      else
        session.member = owner
        session.email = owner.emails_array.first
      end
    when Admin
      session.admin = owner
      session.email = owner.email
    end
    session.assign_attributes(attributes)
    session.save!
    session
  end

  def set_session_cookie(session)
    encrypted = encrypted_session_cookie(session)
    if respond_to?(:cookies)
      cookies[SessionTracking::SESSION_COOKIE] = encrypted
    elsif respond_to?(:page)
      uri = URI.parse(Capybara.app_host)
      page.driver.browser.set_cookie(
        "#{SessionTracking::SESSION_COOKIE}=#{CGI.escape(encrypted)}; path=/",
        uri)
    end
  end

  def encrypted_session_cookie(session)
    request = ActionDispatch::Request.new(Rails.application.env_config)
    jar = ActionDispatch::Cookies::CookieJar.build(request, {})
    jar.encrypted[SessionTracking::SESSION_COOKIE] = "#{Tenant.current}:#{session.token}"
    jar[SessionTracking::SESSION_COOKIE]
  end
end
