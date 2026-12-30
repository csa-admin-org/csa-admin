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
      candidate = build_renewal_candidate(attrs)
      renewal = MembershipRenewal.new(@membership)
      valid_cycle = renewal.validate_delivery_cycle(candidate, attrs)
      valid_quantity = renewal.validate_basket_quantity(candidate, attrs)
      valid_complements = renewal.validate_basket_complements(candidate, attrs)
      unless valid_cycle && valid_quantity && valid_complements
        @membership = candidate
        return render :new, status: :unprocessable_entity
      end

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

  def set_basket_complements(membership = @membership, submitted = nil)
    complement_ids =
      BasketComplement
        .visible
        .member_ordered
        .select { |bc| bc.deliveries_count.positive? }
        .map(&:id)
    submitted_by_id =
      if submitted
        submitted.values.each_with_object({}) { |attrs, h|
          h[attrs[:basket_complement_id].to_i] = attrs[:quantity]
        }
      end
    complement_ids.each do |id|
      quantity =
        if submitted_by_id
          submitted_by_id[id] || 0
        else
          current_member
            .last_membership
            .memberships_basket_complements
            .find { |mbc| mbc.basket_complement_id == id }
            &.quantity || 0
        end
      membership.memberships_basket_complements.build(
        quantity: quantity,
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
    permitted[:memberships_basket_complements_attributes]&.reject! { |_, attrs|
      raw = attrs["quantity"]
      raw.blank? || raw.to_s.strip == "0"
    }
    if Current.org.feature?("price_reductions")
      PriceReduction.scope_public_params(permitted, :selected_price_reduction_id)
    else
      permitted.delete(:member_cards_attributes)
    end
    permitted
  end

  def build_renewal_candidate(attrs)
    @current_membership.dup.tap do |membership|
      membership.assign_attributes(attrs.except(
        :memberships_basket_complements_attributes,
        :member_cards_attributes))
      membership.renewal_decision = "renew"
      set_basket_complements(membership, attrs[:memberships_basket_complements_attributes])
    end
  end

  def membership_renewal
    @membership_renewal ||= MembershipRenewal.new(@current_membership)
  end

  def allow_renewal_basket_quantity?
    membership_renewal.allow_basket_quantity_update?
  end
  helper_method :allow_renewal_basket_quantity?

  def renewal_basket_quantity_min
    membership_renewal.basket_quantity_min
  end
  helper_method :renewal_basket_quantity_min

  def renewal_basket_quantity_max
    membership_renewal.basket_quantity_max
  end
  helper_method :renewal_basket_quantity_max

  def renewal_pricing_params
    attrs = renewal_params.to_unsafe_h
    attrs["basket_quantity"] = @current_membership.basket_quantity unless attrs.key?("basket_quantity")
    attrs.merge("renewal_fiscal_year" => @membership.fy_year + 1)
  end
  helper_method :renewal_pricing_params

  def renewal_permitted_keys
    keys = %i[
      renewal_annual_fee
      renewal_note
      basket_size_id
      activity_participations_demanded_annually
      billing_year_division
    ]
    keys << :basket_quantity if allow_renewal_basket_quantity?
    keys.concat(%i[ depot_id delivery_cycle_id ]) if Current.org.membership_renewal_depot_update?
    keys << :basket_price_extra if Current.org.feature?("basket_price_extra")
    keys << :selected_price_reduction_id if Current.org.feature?("price_reductions")
    keys
  end
  helper_method :renewal_params
end
