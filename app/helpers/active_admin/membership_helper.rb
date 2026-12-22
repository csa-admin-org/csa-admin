# frozen_string_literal: true

module ActiveAdmin::MembershipHelper
  def renew_button(arbre, membership)
    if authorized?(:renew, membership)
      arbre.div do
        panel_button t("active_admin.resource.show.renew"), renew_membership_path(membership),
          icon: "refresh-cw",
          disabled: !membership.can_renew?,
          disabled_tooltip: t("active_admin.resource.show.renew_no_future_deliveries"),
          data: { confirm: t("active_admin.resource.show.confirm") }
      end
    end
  end

  def cancel_renewal_buttons(arbre, membership)
    cancel_renewal_button(arbre, membership,
      action: :cancel,
      path: cancel_membership_path(membership),
      label: t("active_admin.resource.show.cancel_renewal"),
      confirm_key: "active_admin.resource.show.cancel_renewal_confirm",
      renewed_confirm_key: "active_admin.resource.show.cancel_renewed_confirm")
    cancel_renewal_button(arbre, membership,
      action: :cancel_keep_support,
      path: cancel_keep_support_membership_path(membership),
      label: t("active_admin.resource.show.cancel_renewal_keep_support"),
      confirm_key: "active_admin.resource.show.cancel_renewal_keep_support_confirm",
      renewed_confirm_key: "active_admin.resource.show.cancel_renewed_keep_support_confirm")
  end

  def basket_config_rows(arbre, describable, complements_association)
    arbre.row(:basket_size) { basket_size_description(describable, text_only: true, public_name: false) }
    if BasketComplement.kept.any?
      arbre.row(Membership.human_attribute_name(:memberships_basket_complements)) {
        basket_complements_description(complements_association, text_only: true, public_name: false)
      }
    end
  end

  def waiting_member_position(member)
    waiting_member_positions[member.id]
  end

  def waiting_membership_action_notice(member)
    if member.pending? && member.membership_request?
      waiting_membership_validation_notice(member)
    elsif member.waiting_for_membership?
      waiting_membership_activation_notice(member)
    end
  end

  def waiting_membership_action_notice_tone(member)
    :alert if member.validation_waiting_membership_blocked? || member.activation_waiting_membership_blocked?
  end

  def waiting_membership_notice(arbre, message, tone: nil)
    classes = [ "waiting-notice", ("is-#{tone}" if tone) ].compact.join(" ")
    icon_name = { alert: "circle-alert", warning: "triangle-alert" }[tone]

    arbre.para class: classes do
      if icon_name
        arbre.text_node icon(icon_name, class: "waiting-notice-icon", aria_hidden: true)
        arbre.span message
      else
        arbre.text_node message
      end
    end
  end

  def waiting_membership_price_estimate(arbre, member)
    return unless member.validation_creates_membership? || member.can_create_membership?
    return if member.salary_basket?

    membership = member.waiting_membership_preview
    return unless membership&.baskets_count&.positive?

    arbre.details class: "arrow-details waiting-price-estimate" do
      arbre.summary class: "waiting-price-estimate-summary" do
        arbre.span t("active_admin.resource.show.membership_estimated_price"), class: "waiting-price-estimate-label"
        arbre.span cur(membership.price), class: "waiting-price-estimate-amount tabular-nums"
      end
      arbre.div class: "waiting-price-estimate-breakdown full-table" do
        arbre.render "active_admin/memberships/price_breakdown", membership: membership
      end
    end
  end

  def activation_waiting_membership_tooltip(member)
    if member.activation_waiting_membership_year_taken?
      t("active_admin.resource.show.membership_activation_year_taken_tooltip")
    elsif member.activation_waiting_membership_no_delivery?
      t("active_admin.resource.show.membership_activation_no_delivery")
    end
  end

  def validation_waiting_membership_tooltip(member)
    if member.validation_waiting_membership_year_taken?
      t("active_admin.resource.show.membership_activation_year_taken_tooltip")
    elsif member.validation_waiting_membership_no_delivery?
      t("active_admin.resource.show.membership_validation_no_delivery")
    end
  end

  private

  def cancel_renewal_button(arbre, membership, action:, path:, label:, confirm_key:, renewed_confirm_key:)
    return unless authorized?(action, membership)

    confirm =
      if membership.renewed?
        t(renewed_confirm_key, id: membership.renewed_membership.id)
      else
        t(confirm_key)
      end

    arbre.div do
      panel_button label, path,
        icon: "circle-x",
        class: "btn btn-sm destructive",
        data: { confirm: confirm }
    end
  end

  def waiting_member_positions
    @waiting_member_positions ||= Member.waiting
      .order(:waiting_started_at, :id)
      .pluck(:id)
      .each.with_index(1)
      .to_h
  end

  def waiting_membership_validation_notice(member)
    if member.validation_waiting_membership_year_taken?
      waiting_membership_year_taken_notice(member)
    elsif Current.org.waiting_list? && !member.direct_membership_start_requested?
      t("active_admin.resource.show.membership_validation_waiting_list")
    elsif member.waiting_membership_deliveries?
      t("active_admin.resource.show.membership_validation_start_on", date: l(member.waiting_membership_start_on))
    else
      t("active_admin.resource.show.membership_validation_no_delivery")
    end
  end

  def waiting_membership_activation_notice(member)
    if member.activation_waiting_membership_year_taken?
      waiting_membership_year_taken_notice(member)
    elsif member.waiting_membership_deliveries?
      t("active_admin.resource.show.membership_activation_start_on", date: l(member.waiting_membership_start_on))
    else
      t("active_admin.resource.show.membership_activation_no_delivery")
    end
  end

  def waiting_membership_year_taken_notice(member)
    membership = member.waiting_membership_blocking
    t("active_admin.resource.show.membership_activation_year_taken_html",
      membership_url: membership_path(membership))
  end
end
