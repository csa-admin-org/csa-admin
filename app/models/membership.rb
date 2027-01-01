# frozen_string_literal: true

require "rounding"

class Membership < ApplicationRecord
  include HasDescription
  include Timeframe, Absence, AbsencesIncludedRemindable,
          BasketShifts, BasketOverrides, Trial, Renewal, Pricing, Activity,
          PriceReduction, MemberUpdatable
  include Auditing # Must come after all other concerns
  include Searchable

  searchable :id, :started_on, :ended_on, :price, priority: 2, date: :ended_on

  attribute :new_config_from, :date

  belongs_to :member, counter_cache: true
  belongs_to :basket_size
  belongs_to :depot
  belongs_to :delivery_cycle
  belongs_to :alternate_depot, class_name: "Depot", optional: true
  belongs_to :alternate_delivery_cycle, class_name: "DeliveryCycle", optional: true
  has_many :baskets, dependent: :destroy
  has_one :next_basket, -> { merge(Basket.deliverable.coming) }, class_name: "Basket"
  has_many :basket_sizes, -> { reorder_by_name }, through: :baskets
  has_many :depots, -> { distinct.reorder(:position) }, through: :baskets
  has_many :deliveries, through: :baskets
  has_many :basket_complements, -> { reorder_by_name }, source: :complements, through: :baskets
  has_many :memberships_basket_complements, dependent: :destroy, validate: true
  has_many :subscribed_basket_complements, -> { reorder_by_name },
    source: :basket_complement,
    through: :memberships_basket_complements
  has_many :invoices, as: :entity
  has_one :promotion_claim, -> { not_voided.order(id: :desc) }

  attr_accessor :promotion_id, :ended_during_trial, :voided_promotion_claim_id
  has_many :forced_deliveries, dependent: :destroy
  has_many :bidding_round_pledges,
    class_name: "BiddingRound::Pledge",
    dependent: :destroy

  accepts_nested_attributes_for :memberships_basket_complements, allow_destroy: true

  after_initialize do
    unless new_record?
      self.new_config_from ||= [ [ Date.current, started_on ].max, ended_on ].min
    end
  end
  before_validation do
    if started_on && ended_on
      # Keep new_config_from within the membership period range
      self.new_config_from = [ [ new_config_from || Date.current, started_on ].max, ended_on ].min
    end
    set_default_prices
  end

  validates :member, presence: true
  validates :delivery_cycle, presence: true
  validates :basket_quantity, numericality: { greater_than_or_equal_to: 0 }, presence: true
  validates :basket_size_price, numericality: { greater_than_or_equal_to: 0 }, presence: true
  validates :depot_price, numericality: { greater_than_or_equal_to: 0 }, presence: true
  validates :delivery_cycle_price, numericality: { greater_than_or_equal_to: 0 }, presence: true
  validates :basket_price_extra, numericality: true, presence: true
  validates :baskets_annual_price_change, numericality: true
  validates :basket_complements_annual_price_change, numericality: true
  validates :billing_year_division, presence: true, inclusion: { in: Organization.billing_year_divisions }
  validates :alternate_depot_price, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validate :cannot_update_dates_when_renewed
  validate :only_one_per_year
  validate :unique_subscribed_basket_complement_id
  validate :at_least_one_basket
  validate :alternate_depot_coherence

  after_create :setup_new_membership!
  after_update :sync_baskets_after_update!
  after_destroy :cleanup_on_destroy!

  # Order matters: link renewal → sync states → recalculate price
  after_commit :finalize_after_create!, on: :create
  after_commit :finalize_after_save!, on: %i[create update]
  after_touch :update_member_and_baskets!

  scope :with_memberships_basket_complement, ->(id) {
    left_joins(:memberships_basket_complements)
      .where(memberships_basket_complements: { basket_complement_id: id })
  }
  scope :with_price_reduction, ->(id) {
    if id.present?
      where(id: MembershipPriceReduction.where(price_reduction_id: id).select(:membership_id))
    else
      all
    end
  }
  scope :with_promotion, ->(id) {
    if id.present?
      where(id: PromotionClaim.where(promotion_id: id).select(:membership_id))
    else
      all
    end
  }

  def self.ransackable_scopes(_auth_object = nil)
    super + %i[
      renewal_state_eq
      with_memberships_basket_complement
      with_price_reduction
      with_promotion
      activity_participations_missing_eq
      activity_participations_missing_gt
      activity_participations_missing_lt
    ]
  end

  def self.human_attribute_name(attr, *args)
    if attr.to_s == "basket_price_extra_title"
      Current.org.basket_price_extra_title
    else
      super
    end
  end

  def self.default_started_on(delivery)
    [ Date.current, delivery.fy_range.min ].max if delivery
  end

  def self.used_delivery_cycle_ids_for(year)
    during_year(year).distinct.pluck(:delivery_cycle_id)
  end

  def self.basket_price_extra_used?
    where.not(basket_price_extra: 0).exists? ||
      Basket.unscoped.where.not(price_extra: 0).exists?
  end

  def self.preload_csv_export(memberships)
    records = memberships.to_a
    ids = records.map(&:id)
    return records if ids.empty?

    used_by_id = Basket.definitely_absent
      .unscope(:joins, :order)
      .where(membership_id: ids)
      .where.not(
        BasketShift
          .where("basket_shifts.membership_id = baskets.membership_id")
          .where("basket_shifts.source_delivery_id = baskets.delivery_id")
          .arel.exists)
      .group(:membership_id)
      .count

    extras_by_id = Basket.billable
      .unscope(:joins, :order)
      .where(membership_id: ids)
      .group(:membership_id)
      .sum("quantity * calculated_price_extra")

    complement_totals = Basket.billable
      .unscope(:joins, :order)
      .where(membership_id: ids)
      .joins(:baskets_basket_complements)
      .group("baskets.membership_id", "baskets_basket_complements.basket_complement_id")
      .sum("baskets_basket_complements.quantity * baskets_basket_complements.price")

    complement_groups = complement_totals.each_with_object(Hash.new { |h, k| h[k] = [] }) { |(key, total), hash|
      hash[key.first] << total
    }

    records.each do |membership|
      membership.preload_csv_aggregates!(
        absences_included_used: used_by_id[membership.id] || 0,
        baskets_price_extra_total: extras_by_id[membership.id] || 0,
        basket_complements_price_groups: complement_groups[membership.id] || [])
    end
    records
  end

  def preload_csv_aggregates!(absences_included_used:, baskets_price_extra_total:, basket_complements_price_groups:)
    @csv_absences_included_used = absences_included_used
    @csv_baskets_price_extra = rounded_price(baskets_price_extra_total)
    @csv_basket_complements_price = basket_complements_price_groups.sum { |total|
      rounded_price(total)
    }
  end

  def basket_description(public_name: false)
    describe(basket_size, basket_quantity, public_name: public_name)
  end

  def can_destroy?
    !renewed? && current_or_future_year?
  end

  def can_stop?
    !renewed? && started_on < Date.current && ended_on > Date.current &&
      delivery_cycle&.deliveries_in(started_on..Date.current)&.any?
  end

  def stop!
    update!(ended_on: Date.current)
  end

  def can_update?
    current_or_future_year?
  end

  def can_send_email?
    member.emails?
  end

  def state
    if current?
      trial? ? "trial" : "ongoing"
    elsif future?
      "future"
    else
      "past"
    end
  end

  # Populates this (new) membership's attributes and nested basket complements
  # from the member's waiting_* settings. Used for admin quick-create and
  # pre-filling the new membership form from a waiting/pending member.
  def populate_from_waiting_member!(member)
    self.member_id ||= member.id
    self.basket_size_id ||= member.waiting_basket_size_id
    if member.waiting_basket_quantity.present?
      self.basket_quantity = member.waiting_basket_quantity
    end
    if Current.org.feature?("basket_price_extra") && member.waiting_basket_price_extra
      self.basket_price_extra = member.waiting_basket_price_extra
    end
    unless member.waiting_activity_participations_demanded_annually.nil?
      self.activity_participations_demanded_annually = member.waiting_activity_participations_demanded_annually
    end
    self.activity_participations_annual_price_change = nil
    self.depot_id ||= member.waiting_depot_id
    self.delivery_cycle_id ||= member.waiting_delivery_cycle_id
    member.members_basket_complements.each do |mbc|
      memberships_basket_complements.build(
        basket_complement_id: mbc.basket_complement_id,
        quantity: mbc.quantity)
    end
    self.billing_year_division = member.waiting_billing_year_division
    apply_waiting_price_reduction!(member)
    self
  end

  # Sets sensible started_on/ended_on for a brand-new membership based on the
  # next upcoming delivery and the fiscal year containing it. When a delivery
  # cycle is provided, its next delivery is used before the global one.
  def populate_default_period_from_next_delivery!(delivery_cycle: self.delivery_cycle, fallback: true)
    next_delivery = delivery_cycle&.next_delivery
    next_delivery ||= Delivery.next if fallback
    return unless next_delivery

    self.started_on ||= self.class.default_started_on(next_delivery)
    self.ended_on ||= next_delivery.fy_range.max
    self
  end

  def first_delivery
    baskets.first&.delivery
  end

  def last_delivery
    baskets.last&.delivery
  end

  def update_baskets_counts!
    return if destroyed?

    today = self.class.connection.quote(Date.current)
    baskets_count, past_baskets_count = baskets.billable.filled.unscope(:order).pick(
      Arel.sql("COUNT(DISTINCT baskets.id)"),
      Arel.sql("COUNT(DISTINCT CASE WHEN deliveries.date < #{today} THEN baskets.id END)"))
    trial_baskets_count = baskets.unscope(:joins, :order).trial.count
    remaining_trial_baskets_count = trial_baskets_count.positive? ? baskets.coming.trial.count : 0

    update_columns(
      baskets_count: baskets_count.to_i,
      past_baskets_count: past_baskets_count.to_i,
      remaining_trial_baskets_count: remaining_trial_baskets_count,
      trial_baskets_count: trial_baskets_count)
  end

  def create_basket!(delivery)
    baskets.create!(basket_attributes_for(delivery))
  end

  # Empty target for a shift onto a date this cycle does not already include.
  # Quantity 0 and no complements: the shift adds the source quantities once.
  def create_shift_receptacle!(delivery)
    did, dprice = depot_for(delivery)
    baskets.create!(
      delivery: delivery,
      delivery_cycle_price: delivery_cycle_price,
      basket_size: basket_size,
      basket_size_price: basket_price_for(delivery),
      price_extra: basket_price_extra,
      quantity: 0,
      depot: depot_record_for(did),
      depot_price: dprice,
      skip_add_complements: true)
  end

  def refresh_after_baskets_update!
    save!(validate: false)
    # save! is a no-op when no membership attributes changed (baskets were
    # added/removed under no_touching). Always refresh the formula outputs
    # and the price cache.
    update_absences_included!
    set_activity_participations
    update_columns(
      activity_participations_demanded: activity_participations_demanded,
      activity_participations_annual_price_change: activity_participations_annual_price_change)
    update_price_and_invoices_amount!
  end

  def refresh_after_complements_change!
    update_baskets_counts!
    update_price_and_invoices_amount!
  end

  def fiscal_year_has_basket_size_price_percentage?
    return false unless started_on

    Delivery.during_year(fy_year).where.not(basket_size_price_percentage: nil).exists?
  end

  private

  def setup_new_membership!
    create_baskets!
    clear_member_waiting_info!
    sync_price_reduction!(enforce: true)
  end

  def sync_baskets_after_update!
    remember_trial_end!
    sync_baskets_with_started_on_change!
    sync_baskets_with_ended_on_change!
    sync_baskets_with_config_change!
    delete_bidding_round_pledge_on_basket_size_change!
    sync_price_reduction!(enforce: true)
  end

  def cleanup_on_destroy!
    update_renewal_of_previous_membership_after_deletion
    destroy_or_cancel_invoices!
    member.reload.review_active_state!
  end

  def finalize_after_create!
    update_renewal_of_previous_membership_after_creation
  end

  def finalize_after_save!
    price_updated = false
    update_member_and_baskets!
    price_updated = true
  ensure
    update_price_and_invoices_amount! unless price_updated || destroyed?
  end

  # after_commit no longer has saved_change. A commitment claim voids only
  # when this save shortened the membership. trial_only? is checked later,
  # once the baskets past the new end date are gone.
  def remember_trial_end!
    return unless saved_change_to_ended_on? || saved_change_to_renew?
    return unless ended_on_before_last_save && ended_on < ended_on_before_last_save

    self.ended_during_trial = true
  end

  def sync_baskets_with_started_on_change!
    if saved_change_to_attribute?(:started_on) && attribute_before_last_save(:started_on)
      destroy_baskets!(fiscal_year.range.min...started_on)
      if attribute_before_last_save(:started_on) > started_on
        create_baskets!(started_on...attribute_before_last_save(:started_on))
      end
    end
  end

  def sync_baskets_with_ended_on_change!
    if saved_change_to_attribute?(:ended_on) && attribute_before_last_save(:ended_on)
      destroy_baskets!((ended_on + 1.day)..fiscal_year.range.max)
      if attribute_before_last_save(:ended_on) < ended_on
        create_baskets!((attribute_before_last_save(:ended_on) + 1.day)..ended_on)
      end
    end
  end

  def sync_baskets_with_config_change!
    return unless attributes_config_changed? || memberships_basket_complements_config_changed?

    range = new_config_from..ended_on
    @skip_off_cycle_shift_receptacles = saved_change_to_delivery_cycle_id?
    with_basket_shifts_reapplied!(range) do
      destroy_baskets!(range)
      create_baskets!(range)
      update_absent_baskets!
      reapply_basket_overrides!(range)
    end
    cleanup_orphaned_overrides!
  end

  def delete_bidding_round_pledge_on_basket_size_change!
    return unless saved_change_to_attribute?(:basket_size_id)

    bidding_round = BiddingRound.current_open
    return unless bidding_round

    bidding_round.pledges.where(membership_id: id).destroy_all
  end

  def attributes_config_changed?
    tracked_attributes = %w[
      basket_size_id basket_size_price basket_price_extra basket_quantity
      depot_id depot_price delivery_cycle_id delivery_cycle_price
      alternate_depot_id alternate_depot_price alternate_delivery_cycle_id
      apply_basket_size_price_percentage
    ]
    (saved_changes.keys & tracked_attributes).any? || !new_config_from.today?
  end

  def memberships_basket_complements_config_changed?
    @tracked_memberships_basket_complements_attributes
      && @tracked_memberships_basket_complements_attributes !=
        memberships_basket_complements.map(&:attributes)
  end

  def basket_attributes_for(delivery)
    did, dprice = depot_for(delivery)
    {
      delivery: delivery,
      delivery_cycle_price: delivery_cycle_price,
      basket_size: basket_size,
      basket_size_price: basket_price_for(delivery),
      price_extra: basket_price_extra,
      quantity: basket_quantity,
      depot: depot_record_for(did),
      depot_price: dprice
    }
  end

  def set_default_prices
    self.basket_size_price ||= basket_size&.price
    self.depot_price ||= depot&.price
    self.delivery_cycle_price ||= delivery_cycle&.price
    if alternate_depot_id?
      self.alternate_depot_price ||= alternate_depot&.price
    else
      self.alternate_depot_price = nil
    end
  end

  def basket_price_for(delivery)
    if apply_basket_size_price_percentage
      delivery.basket_size_price_for(basket_size_price)
    else
      basket_size_price
    end
  end

  def depot_for(delivery)
    if alternate_depot_id? && alternate_delivery_cycle&.include_delivery?(delivery)
      [ alternate_depot_id, alternate_depot_price ]
    else
      [ depot_id, depot_price ]
    end
  end

  def depot_record_for(did)
    if did == depot_id
      depot
    elsif did == alternate_depot_id
      alternate_depot
    end
  end

  def reapply_alternate_depot!(target_baskets)
    target_baskets.each do |b|
      if alternate_delivery_cycle.include_delivery?(b.delivery)
        b.update!(depot_id: alternate_depot_id, depot_price: alternate_depot_price)
      end
    end
  end

  def create_baskets!(range = period)
    ActiveRecord::Base.no_touching do
      delivery_cycle.deliveries_in(range).each do |delivery|
        create_basket!(delivery)
      end
    end
  end

  def destroy_baskets!(range)
    ActiveRecord::Base.no_touching do
      baskets.between(range).destroy_all
    end
  end

  def clear_member_waiting_info!
    member.clear_waiting_membership_attributes!
  end

  def update_member_and_baskets!
    update_absent_baskets!
    update_not_billable_baskets!
    member.reload
    updated_membership_ids = member.update_trial_baskets!(current_membership: self)
    update_baskets_counts! unless updated_membership_ids&.include?(id)
    member.review_active_state!
    update_price_and_invoices_amount! unless destroyed?
  end

  def only_one_per_year
    return unless member && started_on

    if member.memberships.during_year(fy_year).where.not(id: id).exists?
      errors.add(:member, :taken)
    end
  end

  def at_least_one_basket
    if started_on && ended_on && started_on <= ended_on && delivery_cycle&.deliveries_in(period)&.none?
      errors.add(:base, :no_deliveries)
    end
  end

  def cannot_update_dates_when_renewed
    if renewed? && started_on_changed?
      errors.add(:started_on, :renewed)
    end
    if renewed? && ended_on_changed?
      errors.add(:ended_on, :renewed)
    end
  end

  def unique_subscribed_basket_complement_id
    used_basket_complement_ids = []
    memberships_basket_complements.each do |mbc|
      if mbc.basket_complement_id.in?(used_basket_complement_ids)
        mbc.errors.add(:basket_complement_id, :taken)
        errors.add(:base, :invalid)
      end
      used_basket_complement_ids << mbc.basket_complement_id
    end
  end

  def alternate_depot_coherence
    has_depot = alternate_depot_id.present?
    has_cycle = alternate_delivery_cycle_id.present?

    if has_depot != has_cycle
      errors.add(:alternate_depot, :alternate_depot_without_cycle)
      errors.add(:alternate_delivery_cycle, :alternate_depot_without_cycle)
      return
    end
    return unless has_depot && has_cycle

    if alternate_delivery_cycle_id == delivery_cycle_id
      errors.add(:alternate_delivery_cycle, :alternate_cycle_same_as_main)
      return
    end

    if period && delivery_cycle && alternate_delivery_cycle
      main_ids = delivery_cycle.deliveries_in(period).map(&:id)
      alt_ids = alternate_delivery_cycle.deliveries_in(period).map(&:id)
      if (main_ids & alt_ids).empty?
        errors.add(:alternate_delivery_cycle, :alternate_cycle_no_shared_deliveries)
      end
    end
  end
end
