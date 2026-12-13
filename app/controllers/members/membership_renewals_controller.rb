# frozen_string_literal: true

class Members::MembershipRenewalsController < Members::BaseController
  before_action :load_membership
  before_action :ensure_member_can_decide_renewal!
  before_action :redirect_renewal_decision_params!, only: :new

  def new
    reduction = @current_membership.price_reduction
    @membership = @current_membership.dup
    @membership.renewal_decision = params[:decision]
    if reduction&.renew? && reduction.visible? && !reduction.discarded?
      @membership.selected_price_reduction_id = reduction.id
    end
    set_renewal_delivery_cycle
    set_basket_complements
  end

  def create
    case params.require(:membership).require(:renewal_decision)
    when "cancel"
      @membership.cancel!(renewal_params)
      flash[:notice] = t(".flash.canceled")
    when "renew"
      attrs = renewal_params
      return render_invalid_renewal(attrs) if invalid_renewal_delivery_cycle?(attrs)

      attrs = resolve_renewal_delivery_cycle(attrs)
      save_renewal_cards!
      membership = @membership.renew!(attrs)
      flash[:notice] = t(".flash.renewed")
      flash[:alert] = t(".flash.price_reduction_skipped") if membership.price_reduction_skipped
    end

    redirect_to members_memberships_path
  rescue => e
    Rails.error.report(e, context: {
      member_id: current_member.id,
      membership_id: @membership&.id
    })
    redirect_back fallback_location: members_memberships_path, alert: t(".flash.error")
  end

  private

  def load_membership
    @current_membership = current_member.last_membership
    @membership = @current_membership
    raise ActiveRecord::RecordNotFound unless @membership&.renewal_opened?
  end

  def ensure_member_can_decide_renewal!
    return if @membership.member_can_decide_renewal?

    redirect_to member_renewal_fallback_path
  end

  def member_renewal_fallback_path
    if current_member.can_re_register?
      new_members_member_path
    else
      members_memberships_path
    end
  end

  def set_renewal_delivery_cycle
    year = @membership.fy_year + 1
    return if @membership.delivery_cycle&.deliveries_count_for(year)&.positive?

    checked = helpers.visible_delivery_cycles_collection(
      membership: @membership,
      only_with_future_deliveries: true
    ).find { |_, _, html| html[:checked] }

    @membership.delivery_cycle_id = checked[1] if checked
  end

  def set_basket_complements
    complement_ids =
      BasketComplement
        .visible
        .member_ordered
        .select { |bc| bc.deliveries_count.positive? }
        .map(&:id)
    complement_ids.each do |id|
      quantity =
        current_member
          .last_membership
          .memberships_basket_complements
          .find { |mbc| mbc.basket_complement_id == id }
          &.quantity
      @membership.memberships_basket_complements.build(
        quantity: quantity || 0,
        basket_complement_id: id)
    end
  end

  def redirect_renewal_decision_params!
    return if params.dig(:membership, :renewal_note) # pricing frame update

    if decision = params.dig(:membership, :renewal_decision)
      redirect_to url_for(decision: decision)
    end
  end

  def save_renewal_cards!
    return unless Current.org.feature?("price_reductions")

    cards = params.fetch(:membership, {}).permit(
      :selected_price_reduction_id,
      member_cards_attributes: [ :id, :price_reduction_card_id, :name, :number, :expires_on ])
    PriceReduction.scope_public_params(cards, :selected_price_reduction_id)
    return if cards[:member_cards_attributes].blank?

    current_member.update!(cards.except(:selected_price_reduction_id))
  end

  def renewal_params
    permitted = params
      .require(:membership)
      .permit(*renewal_permitted_keys,
        memberships_basket_complements_attributes: [
          :basket_complement_id, :quantity
        ],
        member_cards_attributes: [
          :id, :price_reduction_card_id, :name, :number, :expires_on
        ])
    permitted[:memberships_basket_complements_attributes]&.select! { |i, attrs|
      attrs["quantity"].to_i > 0
    }
    if Current.org.feature?("price_reductions")
      PriceReduction.scope_public_params(permitted, :selected_price_reduction_id)
    else
      permitted.delete(:member_cards_attributes)
    end
    permitted
  end

  def invalid_renewal_delivery_cycle?(attrs)
    return false unless Current.org.membership_renewal_depot_update?

    depot_id = attrs[:depot_id].presence&.to_i || @current_membership.depot_id
    cycle_id = attrs[:delivery_cycle_id].presence&.to_i

    if cycle_id.nil?
      return false if depot_id == @current_membership.depot_id

      depot = Depot.kept.find_by(id: depot_id)
      return true unless depot
      return false if depot.delivery_cycle_ids.include?(@current_membership.delivery_cycle_id)
      return true if DeliveryCycle.visible?

      renewal_depot_cycle_id(depot).nil?
    else
      return false if depot_id == @current_membership.depot_id && cycle_id == @current_membership.delivery_cycle_id

      depot = Depot.kept.find_by(id: depot_id)
      return true unless depot

      !depot.delivery_cycle_ids.include?(cycle_id)
    end
  end

  def resolve_renewal_delivery_cycle(attrs)
    return attrs unless Current.org.membership_renewal_depot_update?
    return attrs if attrs[:delivery_cycle_id].present?

    depot_id = attrs[:depot_id].presence&.to_i
    return attrs unless depot_id && depot_id != @current_membership.depot_id

    depot = Depot.kept.find_by(id: depot_id)
    return attrs unless depot
    return attrs if depot.delivery_cycle_ids.include?(@current_membership.delivery_cycle_id)

    attrs.merge(delivery_cycle_id: renewal_depot_cycle_id(depot))
  end

  def renewal_depot_cycle_id(depot)
    year = @current_membership.fy_year + 1
    cycles = depot.delivery_cycles.select { |dc| dc.deliveries_count_for(year).positive? }
    (cycles.max_by { |dc| [ dc.billable_deliveries_count, dc.depot_ids.size ] } || depot.primary_delivery_cycle)&.id
  end

  def render_invalid_renewal(attrs)
    @membership = @current_membership.dup
    @membership.assign_attributes(attrs.except(
      :memberships_basket_complements_attributes,
      :member_cards_attributes))
    @membership.renewal_decision = "renew"
    @membership.errors.add(:delivery_cycle_id, :not_available_for_depot)
    set_basket_complements
    render :new, status: :unprocessable_entity
  end

  def renewal_permitted_keys
    keys = %i[
      renewal_annual_fee
      renewal_note
      basket_size_id
      activity_participations_demanded_annually
      billing_year_division
    ]
    keys.concat(%i[ depot_id delivery_cycle_id ]) if Current.org.membership_renewal_depot_update?
    keys << :basket_price_extra if Current.org.feature?("basket_price_extra")
    keys << :selected_price_reduction_id if Current.org.feature?("price_reductions")
    keys
  end
  helper_method :renewal_params
end
