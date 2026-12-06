# frozen_string_literal: true

class Members::BaseController < ApplicationController
  include OrganizationsHelper
  include ReadOnlyAdminOriginatedMemberSession

  layout "members"

  before_action :authenticate_member!
  before_action :ensure_admin_originated_session_is_read_only!
  around_action :set_time_zone

  helper_method :current_member
  helper_method :current_order
  helper_method :member_registration_form?
  helper_method :member_login_form?

  private

  def authenticate_member!
    if member = current_member || auto_sign_in_demo_member_in_dev
      set_observability_context(
        subdomain: Current.org.members_subdomain,
        member_id: member.id,
        session_id: current_session.id)
      update_last_usage(current_session)
    elsif current_session&.expired?
      delete_session_cookie
      redirect_to members_login_path, alert: t("sessions.flash.expired")
    else
      delete_session_cookie
      redirect_to members_login_path, alert: t("sessions.flash.required")
    end
  end

  def current_order
    nil
  end

  def member_registration_form?
    controller_path == "members/members" && action_name.in?(%w[new create])
  end

  def member_login_form?
    controller_path == "members/sessions" && action_name.in?(%w[new create])
  end

  def current_member
    unexpired_current_session&.member
  end

  def auto_sign_in_demo_member_in_dev
    return unless Rails.env.development?
    return unless Tenant.demo?
    return unless request.subdomain == Current.org.members_subdomain
    return unless Rails.app.creds.option(:auto_sign_in_admin_email)

    email = demo_member_auto_sign_in_email
    return unless email

    session = Session.create!(
      remote_addr: request.remote_addr,
      user_agent: request.env.fetch("HTTP_USER_AGENT", "-"),
      member_email: email)
    sign_in_session(session)
    session.member
  end

  def demo_member_auto_sign_in_email
    Member
      .kept
      .joins(:memberships)
      .merge(Membership.current)
      .order(:id)
      .distinct
      .each do |member|
        email = member.active_emails.find { |e| Truemail.valid?(e, with: :regex) }
        return email if email
      end
    nil
  end

  def set_time_zone
    time_zone = current_member&.time_zone || Current.org.time_zone
    Time.use_zone(time_zone) { yield }
  end

  def set_locale
    params_locale = params[:locale]&.first(2)
    if params_locale.in?(Current.org.languages)
      cookies.permanent[:locale] = params_locale
    end
    unless cookies[:locale].in?(Current.org.languages)
      cookies.delete(:locale)
    end
    I18n.locale =
      current_member&.language
      || cookies[:locale]
      || Current.org.languages.first
  end

  def current_shop_delivery
    return unless feature?("shop")

    @current_shop_delivery ||=
      Delivery
        .shop_open
        .where(id: coming_delivery_ids)
        .next
  end
  helper_method :current_shop_delivery

  def next_shop_delivery
    return unless feature?("shop")
    return unless current_shop_delivery

    @next_shop_delivery ||=
      Delivery
        .shop_open
        .where.not(id: current_shop_delivery.id)
        .where(id: coming_delivery_ids)
        .next
  end
  helper_method :next_shop_delivery

  def shop_special_deliveries
    return [] unless feature?("shop")
    return [] unless shop_depot = current_member.shop_depot

    @shop_special_deliveries ||=
      Shop::SpecialDelivery.coming.open.select { |sd|
        sd.shop_open?(depot_id: shop_depot.id, ignore_closing_at: true)
      }
  end
  helper_method :shop_special_deliveries

  def coming_delivery_ids
    if current_member.use_shop_depot?
      depot = current_member.shop_depot
      delivery_cycle = current_member.shop_delivery_cycle
      Delivery
        .coming
        .select { |delivery|
          delivery.shop_open?(depot_id: depot.id, ignore_closing_at: true)
            && depot.include_delivery?(delivery)
            && (!delivery_cycle || delivery_cycle.include_delivery?(delivery))
        }
        .map(&:id)
    else
      current_member
        .baskets
        .coming
        .includes(:delivery)
        .select { |basket|
          basket.delivery.shop_open?(depot_id: basket.depot_id, ignore_closing_at: true)
        }
        .map(&:delivery_id)
    end
  end
end
