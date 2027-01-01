# frozen_string_literal: true

# Handles all pricing calculations and invoice-related logic for memberships.
#
# This concern centralizes the complex pricing calculations that determine
# the total cost of a membership based on basket sizes, depots, delivery
# cycles, complements, and various price adjustments.
#
# Price Components:
#   - basket_sizes_price: Base price for all baskets based on size
#   - baskets_price_extra: Dynamic extra pricing per basket
#   - basket_complements_price: Price for all subscribed complements
#   - depots_price: Delivery depot fees
#   - deliveries_price: Delivery cycle fees
#   - baskets_annual_price_change: Annual adjustment to basket prices
#   - basket_complements_annual_price_change: Annual adjustment to complement prices
#   - activity_participations_annual_price_change: Price adjustment for activity participation
#
module Membership::Pricing
  extend ActiveSupport::Concern

  def billable?
    fy_year >= Current.fy_year
      && (missing_invoices_amount.positive? || overcharged_invoices_amount?)
  end

  def first_billable_delivery
    rel = baskets.filled.billable
    (rel.trial.last || rel.first)&.delivery
  end

  def first_non_trial_billable_delivery
    rel = baskets.filled.billable
    (rel.not_trial.first || rel.trial.last)&.delivery
  end

  def baskets_annual_price_change=(price)
    super rounded_price(price.to_f)
  end

  def basket_complements_annual_price_change=(price)
    super rounded_price(price.to_f)
  end

  def basket_sizes_price
    if association(:baskets).loaded?
      rounded_price(
        baskets
          .select(&:billable)
          .sum { |basket| basket.quantity * basket.basket_size_price })
    else
      rounded_price(
        baskets
          .unscope(:joins, :order)
          .billable
          .sum("quantity * basket_size_price"))
    end
  end

  def basket_size_total_price(basket_size_id)
    rounded_price(
      baskets
        .unscope(:joins, :order)
        .billable
        .where(basket_size_id: basket_size_id)
        .sum("quantity * basket_size_price"))
  end

  def baskets_price_extra
    return @csv_baskets_price_extra if defined?(@csv_baskets_price_extra)

    if association(:baskets).loaded?
      rounded_price(
        baskets
          .select(&:billable)
          .sum { |basket| basket.quantity * basket.calculated_price_extra })
    else
      rounded_price(
        baskets
          .unscope(:joins, :order)
          .billable
          .sum("quantity * calculated_price_extra"))
    end
  end

  def basket_complements_price
    return @csv_basket_complements_price if defined?(@csv_basket_complements_price)

    if baskets_with_complements_loaded?
      baskets
        .select(&:billable)
        .flat_map(&:baskets_basket_complements)
        .group_by(&:basket_complement_id)
        .values
        .sum { |complements| rounded_price(complements.sum { |c| c.quantity * c.price }) }
    else
      baskets
        .unscope(:joins, :order)
        .billable
        .joins(:baskets_basket_complements)
        .group("baskets_basket_complements.basket_complement_id")
        .sum("baskets_basket_complements.quantity * baskets_basket_complements.price")
        .values
        .sum { |total| rounded_price(total) }
    end
  end

  def basket_complement_total_price(basket_complement)
    rounded_price(
      baskets
        .unscope(:joins, :order)
        .billable
        .joins(:baskets_basket_complements)
        .where(baskets_basket_complements: { basket_complement: basket_complement })
        .sum("baskets_basket_complements.quantity * baskets_basket_complements.price"))
  end

  def depots_price
    if association(:baskets).loaded?
      baskets
        .select(&:billable)
        .group_by(&:depot_id)
        .values
        .sum { |group| rounded_price(group.sum { |basket| basket.quantity * basket.depot_price }) }
    else
      baskets
        .unscope(:joins, :order)
        .billable
        .group(:depot_id)
        .sum("quantity * depot_price")
        .values
        .sum { |total| rounded_price(total) }
    end
  end

  def depot_total_price(depot_id)
    rounded_price(
      baskets
        .unscope(:joins, :order)
        .billable
        .where(depot_id: depot_id)
        .sum("quantity * depot_price"))
  end

  # Follow basket quantities, like basket size and depot prices.
  def deliveries_price
    if association(:baskets).loaded?
      rounded_price(
        baskets
          .select(&:billable)
          .sum { |basket| basket.quantity * basket.delivery_cycle_price })
    else
      rounded_price(
        baskets
          .unscope(:joins, :order)
          .billable
          .sum("baskets.quantity * baskets.delivery_cycle_price"))
    end
  end

  def missing_invoices_amount
    [ (price || 0) - (invoices_amount || 0), 0 ].max
  end

  def overcharged_invoices_amount?
    invoices.not_canceled.any? && invoices_amount > price
  end

  def cancel_overcharged_invoice!
    return if destroyed?
    return unless current_or_future_year?
    return unless overcharged_invoices_amount?

    invoices.not_canceled.order(:id).last.destroy_or_cancel!
    update_price_and_invoices_amount!
    cancel_overcharged_invoice!
  end

  def price_before_reduction
    if !association(:baskets).loaded? && !defined?(@csv_baskets_price_extra)
      sizes, extras, deliveries = baskets.unscope(:joins, :order).billable.pick(
        Arel.sql("COALESCE(SUM(quantity * basket_size_price), 0)"),
        Arel.sql("COALESCE(SUM(quantity * calculated_price_extra), 0)"),
        Arel.sql("COALESCE(SUM(quantity * delivery_cycle_price), 0)"))
      rounded_price(sizes.to_d) +
        rounded_price(extras.to_d) +
        baskets_annual_price_change +
        basket_complements_price +
        basket_complements_annual_price_change +
        depots_price +
        rounded_price(deliveries.to_d) +
        activity_participations_annual_price_change
    else
      basket_sizes_price +
        baskets_price_extra +
        baskets_annual_price_change +
        basket_complements_price +
        basket_complements_annual_price_change +
        depots_price +
        deliveries_price +
        activity_participations_annual_price_change
    end
  end

  def computed_membership_price
    gross = price_before_reduction - price_reduction_amount.to_d
    [ gross - promotion_amount(gross), 0 ].max
  end

  # Same shape as a price reduction: the claim cuts the membership amount.
  # Pass the amount after the price reduction.
  def promotion_amount(gross)
    return 0 if member.salary_basket?

    redemption = promotion_claim
    return 0 unless redemption&.billable?

    redemption.compute_benefit_amount(gross).to_d
  end

  def preview_pricing!
    set_default_prices
    memberships_basket_complements.each { |mbc| mbc.price ||= mbc.basket_complement&.price }
    set_absences_included_annually_default
    set_activity_participations_demanded_annually_default
    set_activity_participations

    build_preview_baskets
    apply_preview_absences!
    self.baskets_count = baskets.count { |b| b.billable? && !b.empty? }

    sync_price_reduction!(enforce: true)
    apply_preview_promotion_claim!
    self[:price] = computed_membership_price
    self
  end

  def baskets_with_complements_loaded?
    association(:baskets).loaded? &&
      (baskets.empty? || baskets.first.association(:baskets_basket_complements).loaded?)
  end

  private

  def update_price_and_invoices_amount!
    # Always recompute from the database. Callers often have baskets loaded
    # from before an update_all (billable, extras) or insert_all (complements),
    # and the in-memory path would persist a stale cache.
    association(:baskets).reset

    sync_price_reduction!
    apply_posted_promotion!
    void_commitment_ended_in_trial!
    sync_promotion_claim!

    computed_price = computed_membership_price
    computed_invoices_amount = invoices.not_canceled.sum(:memberships_amount)

    # Write to in-memory attributes first so PrevisionalInvoicing
    # and Billing::Invoicer read the fresh values directly.
    self[:price] = computed_price
    self[:invoices_amount] = computed_invoices_amount

    update_columns(
      price: computed_price,
      invoices_amount: computed_invoices_amount,
      previsional_invoicing_amounts: Billing::PrevisionalInvoicing.new(self).compute)
    promotion_claim&.recompute_benefit_amount!
  end

  # The discount is on the price from create, trial included. A commitment
  # claim comes off only when that membership later ends still trial-only.
  def void_commitment_ended_in_trial!
    redemption = promotion_claim
    return unless ended_during_trial
    self.ended_during_trial = false
    return unless redemption&.commitment_required?
    return unless trial_only?

    redemption.void!
    self.promotion_id = nil
    self.voided_promotion_claim_id = redemption.id
    reload_promotion_claim
  end

  # Admin membership form. nil means the form did not post. "" clears it.
  # claim! voids a different live row only after the replacement is redeemable.
  def apply_posted_promotion!
    return if promotion_id.nil?
    return if promotion_id.to_s == promotion_claim&.promotion_id.to_s

    if promotion_id.blank?
      promotion_claim&.void!
      reload_promotion_claim
      return
    end

    code = Promotion.find_redeemable_by_id(promotion_id)
    return unless code

    PromotionClaim.claim!(member, code, membership: self)
    reload_promotion_claim
  end

  # Attaches a waiting claim once the membership has a price, and keeps the
  # snapshotted benefit in step. Ending the membership does not give it back.
  # A commitment claim is voided instead, and only while still trial-only.
  def sync_promotion_claim!
    return if voided_promotion_claim_id

    redemption = promotion_claim || member.promotion_claims.occupying.where(membership_id: nil).first
    return unless redemption
    return if member.salary_basket?

    if redemption.membership_id != id
      redemption.attach!(self)
      reload_promotion_claim
    end
    redemption.recompute_benefit_amount!
  end

  def destroy_or_cancel_invoices!
    invoices.not_canceled.order(id: :desc).each(&:destroy_or_cancel!)
  end

  def rounded_price(price)
    return 0 if member&.salary_basket?

    price.round_to_five_cents
  end

  def build_preview_baskets
    deliveries = delivery_cycle.deliveries_in(period)
    if memberships_basket_complements.any?
      ActiveRecord::Associations::Preloader.new(records: deliveries, associations: :basket_complements).call
    end

    association(:baskets).target = deliveries.map do |delivery|
      Basket.new(basket_attributes_for(delivery).merge(membership: self)).tap(&:prepare_for_preview!)
    end
    association(:baskets).loaded!
  end

  def apply_preview_absences!
    return unless Current.org.feature?("absence")

    self.absences_included = AbsencesIncluded.new(self).preview_count.to_i
    overlapping_absences = member.absences.overlaps(period).to_a

    baskets.each do |basket|
      if (absence = overlapping_absences.find { |a| a.date_range.cover?(basket.delivery.date) })
        basket.state = "absent"
        basket.absence = absence
      end
    end

    remaining = absences_included - baskets.count(&:absent?)
    if remaining.positive?
      baskets.select(&:normal?).last(remaining).each do |basket|
        basket.state = "absent"
      end
    end

    not_billable =
      if Current.org.absences_billed?
        baskets.select(&:absent?).first(absences_included)
      else
        baskets.select(&:absent?)
      end
    not_billable.each do |basket|
      basket.billable = false
      basket.recalculate_price_extra
    end
  end

  def apply_preview_promotion_claim!
    return if member.salary_basket?

    claim = member.promotion_claims.occupying.where(membership_id: nil).first
    return unless claim

    preview_claim = claim.dup
    preview_claim.promotion = claim.promotion
    preview_claim.membership = self
    gross = price_before_reduction - price_reduction_amount.to_d
    preview_claim.benefit_amount = preview_claim.compute_benefit_amount(gross)
    association(:promotion_claim).target = preview_claim
    association(:promotion_claim).loaded!
  end
end
