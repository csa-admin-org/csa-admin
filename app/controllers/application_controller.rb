# frozen_string_literal: true

class ApplicationController < ActionController::Base
  include SessionTracking
  include DemoPageVisitTracking
  include Observability
  include SmartReferer
  include PromotionCookie

  protect_from_forgery with: :exception

  before_action :set_locale
  around_action :set_time_zone

  helper_method :current_admin

  allow_browser versions: { safari: 16.6, chrome: 120, firefox: 128, opera: 106, ie: false }, block: :handle_outdated_browser

  rescue_from ActiveRecord::InvalidForeignKey do
    redirect_back(
      fallback_location: root_path,
      alert: t("active_admin.flash.invalid_foreign_key_alert"))
  end

  rescue_from ActionController::UnknownFormat do
    render plain: "Unsupported media type", status: :unsupported_media_type
  end

  # Raised from request.remote_ip during view render (Propshaft SRI via
  # request.local?). ActionView wraps it; handle it here so AppSignal does
  # not record ActionView::Template::Error.
  rescue_from ActionDispatch::RemoteIp::IpSpoofAttackError do
    head :bad_request
  end

  # rescue_from cannot catch InvalidType because it's raised during format
  # negotiation inside process_action, before rescue handlers are in scope.
  # Bots/scanners regularly send garbage Accept headers (incl. SQL injections).
  def process_action(*)
    super
  rescue ActionDispatch::Http::MimeNegotiation::InvalidType
    render plain: "Unsupported media type", status: :unsupported_media_type
  end

  def access_denied(exception)
    redirect_back fallback_location: root_path, alert: exception.message
  end

  private

  def authenticate_admin!
    if admin = current_admin
      set_observability_context(subdomain: "admin", admin_id: admin.id, session_id: current_session.id)
      update_last_usage(current_session)
    elsif current_session&.admin_session? && current_session.expired?
      delete_session_cookie
      redirect_to smart_login_path, alert: t("sessions.flash.expired"), allow_other_host: true
    else
      delete_session_cookie
      redirect_to smart_login_path, alert: t("sessions.flash.required"), allow_other_host: true
    end
  end

  def smart_login_path
    if params[:mc_login]
      domain = Rails.app.creds.option(:app_domain)
      if Rails.env.development?
        mc_login_url(Tenant.current, **Tenant.local_url_options("mc.#{domain}", port: request.port))
      else
        mc_login_url(Tenant.current, domain: domain)
      end
    else
      login_path
    end
  end

  def current_admin
    auto_sign_in_admin_in_dev || unexpired_current_session&.then { |session| session.admin if session.admin_session? }
  end
  alias_method :current_user, :current_admin

  def auto_sign_in_admin_in_dev
    return unless Rails.env.development?
    return unless request.subdomain == "admin"
    return unless Rails.app.creds.option(:auto_sign_in_admin_email)

    admin = Admin.find_by!(email: Rails.app.creds.option(:auto_sign_in_admin_email))
    if unexpired_current_session&.admin == admin
      return admin
    end

    session = create_session!(admin)
    sign_in_session(session)
    session.admin
  end

  def set_locale
    params_locale = params[:locale]&.first(2)
    I18n.locale =
      (params_locale.in?(I18n.available_locales.map(&:to_s)) && params_locale)
      || current_admin&.language
      || Current.org.languages.first
  end

  def set_time_zone
    Time.use_zone(Current.org.time_zone) { yield }
  end

  def create_session!(admin)
    Session.create!(
      request: request,
      admin_email: admin.email,
      redeemed_at: Time.current)
  end

  def handle_outdated_browser
    render file: Rails.root.join("public/406-unsupported-browser-#{I18n.locale}.html"), status: :not_acceptable, layout: false
  end
end
