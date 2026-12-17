# frozen_string_literal: true

module SessionTracking
  extend ActiveSupport::Concern

  SESSION_COOKIE = :session_id

  included do
    helper_method :current_session
  end

  private

  def current_session
    return if Tenant.outside?
    return Current.session if Current.session

    if token = session_cookie_token
      Current.session = Session.usable.find_by(token: token)
    end

    delete_session_cookie if Current.session.nil? && cookies[SESSION_COOKIE].present?
    Current.session
  end

  def unexpired_current_session
    session = current_session
    session unless session&.expired?
  end

  def session_cookie_token
    value = cookies.encrypted[SESSION_COOKIE]
    return unless value.is_a?(String)

    tenant, token = value.split(":", 2)
    token if tenant == Tenant.current && token.present?
  end

  def sign_in_session(session)
    raise ArgumentError, "Cannot sign in an unredeemed session" unless session.redeemed_at?

    cookie = session_cookie(session)
    Current.session = session
    cookies.encrypted[SESSION_COOKIE] = cookie
  end

  def sign_out_session
    current_session&.revoke!
    delete_session_cookie
  end

  def delete_session_cookie
    Current.session = nil
    cookies.delete(SESSION_COOKIE, path: "/")
  end

  def session_cookie(session)
    # Explicit Expires is required: a session cookie (no Expires/Max-Age) is
    # dropped when Mobile Safari suspends or kills the tab process, so admins
    # on iPhone must re-login on every visit. Align with server-side TTL.
    {
      value: session_cookie_value(session),
      expires: session.expires_at,
      httponly: true,
      secure: Rails.env.production?,
      same_site: :lax,
      path: "/"
    }
  end

  def session_cookie_value(session)
    tenant = Tenant.current.presence || raise("Cannot issue session cookie outside tenant context")
    token = session.token.presence || raise("Cannot issue session cookie without token")
    "#{tenant}:#{token}"
  end

  def update_last_usage(session)
    return if session.last_used_at && session.last_used_at > 1.hour.ago

    session.update_columns(
      last_used_at: Time.current,
      last_remote_addr: request.remote_ip,
      last_user_agent: request.env.fetch("HTTP_USER_AGENT", "-"))
  end
end
