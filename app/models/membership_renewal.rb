# frozen_string_literal: true

class MembershipRenewal
  MissingDeliveriesError = Class.new(StandardError)

  # "activity_participations" copies both attributes together because price_change depends on demanded_annually.
  OPTIONAL_ATTRIBUTES_MAP = {
    "baskets_annual_price_change" => %w[baskets_annual_price_change],
    "basket_complements_annual_price_change" => %w[basket_complements_annual_price_change],
    "activity_participations" => %w[activity_participations_demanded_annually activity_participations_annual_price_change],
    "absences_included_annually" => %w[absences_included_annually]
  }

  attr_reader :membership, :fiscal_year

  def initialize(membership)
    @membership = membership
    @fiscal_year = Current.org.fiscal_year_for(membership.fy_year + 1)
  end

  def renew!(attrs = {})
    unless Delivery.any_in_year?(@fiscal_year)
      raise MissingDeliveriesError, "Deliveries for the renewed fiscal year are missing."
    end

    validate_delivery_cycle!(attrs)
    attrs = resolve_delivery_cycle(attrs)

    fallback_cycle = membership.ensure_delivery_cycle_for_renewal!
    new_membership = Membership.new(renewed_attrs(attrs))

    if new_membership.delivery_cycle.deliveries_count_for(@fiscal_year.year) == 0
      new_membership.delivery_cycle = fallback_cycle
    end

    if membership.basket_size_id != new_membership.basket_size_id ||
        membership.basket_quantity != new_membership.basket_quantity
      new_membership.baskets_annual_price_change = nil
    end

    renew_complements(new_membership, attrs)
    carry_price_reduction(new_membership, attrs)
    if basket_complements_changed?(new_membership)
      new_membership.basket_complements_annual_price_change = nil
    end

    if activity_participations_demanded_annually_changed?(new_membership)
      new_membership.activity_participations_demanded_annually =
        attrs[:activity_participations_demanded_annually]
      new_membership.activity_participations_annual_price_change = nil
    end

    new_membership.save!
    new_membership
  end

  def valid_delivery_cycle?(attrs = {})
    return true unless Current.org.membership_renewal_depot_update?

    depot_id = attrs[:depot_id].presence&.to_i || membership.depot_id
    cycle_id = attrs[:delivery_cycle_id].presence&.to_i

    if cycle_id.nil?
      return true if depot_id == membership.depot_id

      depot = Depot.kept.find_by(id: depot_id)
      return false unless depot
      return true if depot.delivery_cycle_ids.include?(membership.delivery_cycle_id)
      return false if DeliveryCycle.visible?

      renewal_depot_cycle_id(depot).present?
    else
      return true if depot_id == membership.depot_id && cycle_id == membership.delivery_cycle_id

      depot = Depot.kept.find_by(id: depot_id)
      return false unless depot

      depot.delivery_cycle_ids.include?(cycle_id)
    end
  end

  def allow_basket_quantity_update?
    Current.org.member_form_basket_quantity? || membership.basket_quantity.to_i > 1
  end

  def basket_quantity_min
    membership.basket_quantity.to_i.zero? ? 0 : 1
  end

  def basket_quantity_max
    [ Organization::MEMBER_FORM_MAX_QUANTITY, membership.basket_quantity.to_i ].max
  end

  def validate_delivery_cycle(record, attrs = {})
    return true if valid_delivery_cycle?(attrs)

    record.errors.add(:delivery_cycle_id, :not_available_for_depot)
    false
  end

  def validate_basket_quantity(record, attrs = {})
    return true unless allow_basket_quantity_update?
    return true unless attrs.key?(:basket_quantity)

    raw_qty = attrs[:basket_quantity]
    if raw_qty.blank?
      record.errors.add(:basket_quantity, :blank)
      return false
    end

    qty = begin
      Integer(raw_qty.to_s, 10)
    rescue ArgumentError
      nil
    end
    if qty.nil?
      record.errors.add(:basket_quantity, :not_an_integer)
      false
    elsif qty < basket_quantity_min
      record.errors.add(:basket_quantity, :greater_than_or_equal_to, count: basket_quantity_min)
      false
    elsif qty > basket_quantity_max
      record.errors.add(:basket_quantity, :less_than_or_equal_to, count: basket_quantity_max)
      false
    else
      true
    end
  end

  def validate_basket_complements(record, attrs = {})
    complements_attrs = attrs[:memberships_basket_complements_attributes]
    return true if complements_attrs.blank?

    existing_by_id = membership.memberships_basket_complements.index_by(&:basket_complement_id)
    valid = true
    complements_attrs.each_value do |comp_attrs|
      complement_id = comp_attrs[:basket_complement_id].to_i
      raw_qty = comp_attrs[:quantity]
      mbc = record.memberships_basket_complements.find { |c| c.basket_complement_id == complement_id }
      existing_qty = existing_by_id[complement_id]&.quantity.to_i
      max = [ Organization::MEMBER_FORM_MAX_QUANTITY, existing_qty ].max

      qty = begin
        Integer(raw_qty.to_s, 10)
      rescue ArgumentError
        nil
      end
      if qty.nil?
        mbc ? mbc.errors.add(:quantity, :not_an_integer) : record.errors.add(:base, :invalid)
        valid = false
      elsif qty < 0
        mbc ? mbc.errors.add(:quantity, :greater_than_or_equal_to, count: 0) : record.errors.add(:base, :invalid)
        valid = false
      elsif qty > max
        if mbc
          mbc.errors.add(:quantity, :less_than_or_equal_to, count: max)
        else
          record.errors.add(:base, :invalid)
        end
        valid = false
      end
    end
    valid
  end

  private

  def validate_delivery_cycle!(attrs)
    return if valid_delivery_cycle?(attrs)

    invalid = membership.dup
    invalid.errors.add(:delivery_cycle_id, :not_available_for_depot)
    raise ActiveRecord::RecordInvalid, invalid
  end

  def resolve_delivery_cycle(attrs)
    return attrs unless Current.org.membership_renewal_depot_update?
    return attrs if attrs[:delivery_cycle_id].present?

    depot_id = attrs[:depot_id].presence&.to_i
    return attrs unless depot_id && depot_id != membership.depot_id

    depot = Depot.kept.find_by(id: depot_id)
    return attrs unless depot
    return attrs if depot.delivery_cycle_ids.include?(membership.delivery_cycle_id)

    attrs.merge(delivery_cycle_id: renewal_depot_cycle_id(depot))
  end

  def renewal_depot_cycle_id(depot)
    cycles = depot.delivery_cycles.select { |dc| dc.deliveries_count_for(fiscal_year.year).positive? }
    (cycles.max_by { |dc| [ dc.billable_deliveries_count, dc.depot_ids.size ] } || depot.primary_delivery_cycle)&.id
  end

  def renewed_attrs(attrs = {})
    membership
      .attributes
      .slice(*(%w[
        member_id
        basket_size_id
        basket_quantity
        basket_price_extra
        depot_id
        delivery_cycle_id
        alternate_depot_id
        alternate_depot_price
        alternate_delivery_cycle_id
        billing_year_division
      ] + optional_attributes_to_copy))
      .symbolize_keys
      .merge(
        started_on: fiscal_year.beginning_of_year,
        ended_on: fiscal_year.end_of_year)
      .merge(attrs.slice(*renewable_override_keys))
  end

  def renewable_override_keys
    keys = %i[
      basket_size_id
      depot_id
      delivery_cycle_id
      activity_participations_demanded_annually
      billing_year_division
    ]
    keys << :basket_quantity if allow_basket_quantity_update?
    keys << :basket_price_extra if Current.org.feature?("basket_price_extra")
    keys
  end

  def carry_price_reduction(new_membership, attrs)
    return unless Current.org.feature?("price_reductions")

    reduction =
      if attrs.key?(:selected_price_reduction_id)
        PriceReduction.visible.kept.find_by(id: attrs[:selected_price_reduction_id])
      elsif membership.price_reduction&.renew?
        membership.price_reduction
      end
    return unless reduction

    new_membership.apply_price_reduction!(reduction)
  end

  def renew_complements(new_membership, attrs)
    bc_attrs = []
    if attrs.key?(:memberships_basket_complements_attributes)
      attrs[:memberships_basket_complements_attributes].each { |i, attrs|
        bc_attrs << (membership_basket_complement_attrs(attrs) || attrs)
      }
    else
      membership.memberships_basket_complements.each do |mbc|
        bc_attrs << mbc.slice(*%w[quantity basket_complement_id])
      end
    end
    bc_attrs.each do |attrs|
      new_membership.memberships_basket_complements.build(attrs)
    end
  end

  def membership_basket_complement_attrs(attrs)
    membership
      .memberships_basket_complements
      .where(basket_complement_id: attrs[:basket_complement_id])
      .first
      &.attributes
      &.slice(*%w[
        quantity
        basket_complement_id
      ])
      &.symbolize_keys
      &.merge(attrs)
  end

  def basket_complements_changed?(new_membership)
    membership.memberships_basket_complements.pluck(:basket_complement_id).sort !=
      new_membership.memberships_basket_complements.map(&:basket_complement_id).sort
  end

  def activity_participations_demanded_annually_changed?(new_membership)
    membership.activity_participations_demanded_annually != new_membership.activity_participations_demanded_annually
      || membership.activity_participations_demanded_annually_by_default != new_membership.activity_participations_demanded_annually_by_default
  end

  def optional_attributes_to_copy
    Current.org.membership_renewed_attributes.flat_map do |option|
      OPTIONAL_ATTRIBUTES_MAP[option] || []
    end
  end
end
