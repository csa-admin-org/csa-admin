# frozen_string_literal: true

module Member::Waiting
  extend ActiveSupport::Concern

  included do
    belongs_to :waiting_basket_size, class_name: "BasketSize", optional: true
    belongs_to :waiting_depot, class_name: "Depot", optional: true
    belongs_to :waiting_delivery_cycle, class_name: "DeliveryCycle", optional: true
    belongs_to :waiting_price_reduction, class_name: "PriceReduction", optional: true
    has_and_belongs_to_many :waiting_alternative_depots,
      class_name: "Depot",
      join_table: "members_waiting_alternative_depots",
      optional: true
    has_many :members_basket_complements, dependent: :destroy
    has_many :waiting_basket_complements,
      source: :basket_complement,
      through: :members_basket_complements

    accepts_nested_attributes_for :members_basket_complements, allow_destroy: true

    scope :with_waiting_depots_eq, ->(depot_id) {
      left_joins(:members_waiting_alternative_depots).where(<<-SQL, depot_id: depot_id).distinct
        members.waiting_depot_id = :depot_id OR
        members_waiting_alternative_depots.depot_id = :depot_id
      SQL
    }

    before_validation :clear_stale_waiting_membership_started_on
    before_validation :set_default_waiting_billing_year_division
    before_validation :set_default_waiting_delivery_cycle
    before_validation :clear_waiting_started_at_without_membership_request
    before_validation :move_inactive_to_waiting_list

    validates :waiting_billing_year_division,
      inclusion: { in: proc { Current.org.billing_year_divisions }, allow_nil: true },
      if: :public_create
    validates :waiting_billing_year_division,
      inclusion: { in: Organization.billing_year_divisions, allow_nil: true }
    validates :waiting_basket_size, inclusion: { in: proc { BasketSize.all }, allow_nil: true },
      if: :public_create_or_new_record?
    validates :waiting_basket_size_id, presence: true,
      if: -> { public_create_or_new_record? && waiting_depot }
    validates :waiting_basket_quantity,
      numericality: { only_integer: true, greater_than_or_equal_to: 1 },
      allow_nil: true
    validates :waiting_basket_quantity,
      presence: true,
      numericality: {
        only_integer: true,
        greater_than_or_equal_to: 1,
        less_than_or_equal_to: Organization::MEMBER_FORM_MAX_QUANTITY
      },
      if: -> { public_create && Current.org.member_form_basket_quantity? && waiting_basket_size_id.to_i.positive? }
    validates :waiting_activity_participations_demanded_annually, numericality: true, allow_nil: true
    validates :waiting_activity_participations_demanded_annually,
      numericality: {
        greater_than_or_equal_to: -> { Current.org.activity_participations_form_min || 0 },
        less_than_or_equal_to: -> { Current.org.activity_participations_form_max || 1000 },
        allow_nil: true
      },
      if: -> { public_create && Current.org.feature?("activity") }
    validates :waiting_basket_size_id, presence: true,
      if: -> { public_create && Current.org.member_form_mode == "membership" && BasketSize.visible.exists? }
    validates :waiting_depot, inclusion: { in: proc { Depot.all }, allow_nil: true },
      if: :public_create_or_new_record?
    validates :waiting_depot_id, presence: true,
      if: -> { public_create_or_new_record? && waiting_basket_size }
    validates :waiting_membership_started_on,
      date: { after_or_equal_to: proc { Date.current } },
      allow_nil: true,
      if: :waiting_membership_started_on_change_to_be_saved
    validate :unique_waiting_basket_complement_id
    validate :waiting_delivery_cycle_must_belong_to_waiting_depot, if: :public_create
    validate :waiting_membership_started_on_required_for_admin_create, on: :create
    validate :waiting_price_reduction_card_usable
    validate :complete_waiting_list_request_for_inactive_member, on: :update
  end

  class_methods do
    def waiting_list_available?
      Current.org.waiting_list? || waiting.exists?
    end
  end

  def waiting_for_membership?
    waiting? || (active? && shop_depot_id? && waiting_started_at?)
  end

  def membership_request?
    waiting_basket_size_id.to_i.positive? ||
      waiting_depot_id? ||
      waiting_delivery_cycle_id? ||
      waiting_basket_price_extra.present? ||
      !waiting_activity_participations_demanded_annually.nil? ||
      members_basket_complements.reject(&:marked_for_destruction?).any? ||
      waiting_alternative_depot_ids.any?
  end

  def waiting_basket_description(public_name: false)
    return unless waiting_basket_size

    describe(waiting_basket_size, waiting_basket_quantity || 1, public_name: public_name)
  end

  def assign_waiting_from_last_membership
    membership = last_membership
    return unless membership

    if BasketSize.visible.exists?(id: membership.basket_size_id)
      self.waiting_basket_size_id = membership.basket_size_id
      if Current.org.member_form_basket_quantity? && membership.basket_quantity.to_i.positive?
        self.waiting_basket_quantity = [ membership.basket_quantity, Organization::MEMBER_FORM_MAX_QUANTITY ].min
      end
    end
    if Depot.visible.exists?(id: membership.depot_id)
      self.waiting_depot_id = membership.depot_id
    end
    if waiting_depot_id? && DeliveryCycle.visible? &&
        membership.delivery_cycle&.visible? &&
        waiting_depot.delivery_cycle_ids.include?(membership.delivery_cycle_id)
      self.waiting_delivery_cycle_id = membership.delivery_cycle_id
    end
    extras = Current.org[:basket_price_extras]
    if Current.org.feature?("basket_price_extra") && extras.include?(membership.basket_price_extra.to_f)
      self.waiting_basket_price_extra = membership.basket_price_extra
    end
    if Current.org.feature?("activity")
      demanded = membership.activity_participations_demanded_annually
      min = Current.org.activity_participations_form_min || 0
      max = Current.org.activity_participations_form_max || 1000
      if demanded && demanded >= min && demanded <= max
        self.waiting_activity_participations_demanded_annually = demanded
      end
    end
    if Current.org.billing_year_divisions.include?(membership.billing_year_division)
      self.waiting_billing_year_division = membership.billing_year_division
    end
    assign_waiting_price_reduction(membership)
    catalog_ids = BasketComplement.visible.select { |c| c.deliveries_count.positive? }.map(&:id)
    membership.memberships_basket_complements.each do |mbc|
      next unless catalog_ids.include?(mbc.basket_complement_id)

      members_basket_complements.build(
        basket_complement_id: mbc.basket_complement_id,
        quantity: [ mbc.quantity, Organization::MEMBER_FORM_MAX_QUANTITY ].min)
    end
  end

  def complete_membership_request?
    membership_request? && missing_membership_request_attributes.empty?
  end

  def fresh_waiting_membership_started_on
    waiting_membership_started_on unless stale_waiting_membership_started_on?
  end

  def stale_waiting_membership_started_on?
    waiting_membership_started_on&.past?
  end

  def direct_membership_start_requested?
    fresh_waiting_membership_started_on.present?
  end

  def waiting_delivery_cycle_next_start_on
    return unless (delivery = waiting_delivery_cycle&.next_delivery)

    [
      Date.current,
      delivery.fy_range.min,
      delivery.date.beginning_of_week
    ].max
  end

  def waiting_membership_start_on
    fresh_waiting_membership_started_on.presence || waiting_delivery_cycle_next_start_on
  end

  def waiting_membership_end_on(started_on = waiting_membership_start_on)
    Current.org.fiscal_year_for(started_on).end_of_year if started_on
  end

  def waiting_membership_deliveries?
    return false unless (started_on = waiting_membership_start_on)
    return false unless (ended_on = waiting_membership_end_on(started_on))

    waiting_delivery_cycle&.deliveries_in(started_on..ended_on)&.any?
  end

  def waiting_price_reduction_skip_reason(on: waiting_membership_start_on || Date.current)
    reduction = waiting_price_reduction
    return unless reduction
    return :feature unless Current.org.feature?("price_reductions")

    reduction.skip_reason(
      waiting_price_reduction_gross,
      depot: waiting_depot,
      year: Current.org.fiscal_year_for(on).year,
      member: self,
      on: on)
  end

  def waiting_membership_preview(started_on: waiting_membership_start_on)
    return unless complete_membership_request?
    return unless started_on
    return unless (ended_on = waiting_membership_end_on(started_on))
    return unless waiting_delivery_cycle&.deliveries_in(started_on..ended_on)&.any?

    Membership.new(member: self).tap do |membership|
      membership.populate_from_waiting_member!(self)
      membership.started_on = started_on
      membership.ended_on = ended_on
      membership.preview_pricing!
    end
  end

  def create_membership_from_waiting_request!(started_on: waiting_membership_start_on)
    ensure_complete_membership_request!
    unless started_on
      errors.add(:waiting_delivery_cycle, :no_upcoming_delivery)
      raise ActiveRecord::RecordInvalid, self
    end

    reactivate_for_membership = active? && waiting_for_membership?
    memberships.build.tap do |membership|
      membership.populate_from_waiting_member!(self)
      membership.started_on = started_on
      membership.ended_on = waiting_membership_end_on(started_on)
      membership.save!
      if reactivate_for_membership
        reload
        activate_for_membership!
      end
    rescue ActiveRecord::RecordInvalid => e
      raise if e.record == self

      e.record.errors.full_messages.each { |message| errors.add(:base, message) }
      raise ActiveRecord::RecordInvalid, self
    end
  end

  def can_create_membership?
    waiting_for_membership? &&
      complete_membership_request? &&
      waiting_membership_deliveries? &&
      !waiting_membership_year_taken?
  end

  def validation_creates_membership?
    pending? &&
      complete_membership_request? &&
      !(Current.org.waiting_list? && !direct_membership_start_requested?) &&
      waiting_membership_deliveries? &&
      !waiting_membership_year_taken?
  end

  def validation_waiting_membership_no_delivery?
    pending? &&
      membership_request? &&
      !(Current.org.waiting_list? && !direct_membership_start_requested?) &&
      !waiting_membership_deliveries?
  end

  def validation_waiting_membership_year_taken?
    pending? &&
      direct_membership_would_create? &&
      waiting_membership_year_taken?
  end

  def activation_waiting_membership_no_delivery?
    waiting_for_membership? && complete_membership_request? && !waiting_membership_deliveries?
  end

  def activation_waiting_membership_blocked?
    activation_waiting_membership_no_delivery? || activation_waiting_membership_year_taken?
  end

  def validation_waiting_membership_blocked?
    validation_waiting_membership_no_delivery? || validation_waiting_membership_year_taken?
  end

  def activation_waiting_membership_year_taken?
    waiting_for_membership? && complete_membership_request? && waiting_membership_year_taken?
  end

  def waiting_membership_year_taken?
    waiting_membership_blocking.present?
  end

  def waiting_membership_blocking
    return unless (started_on = waiting_membership_start_on)

    memberships.during_year(Current.org.fiscal_year_for(started_on).year).order(:started_on).first
  end

  def clear_waiting_membership_attributes
    assign_attributes(
      waiting_started_at: nil,
      waiting_basket_size_id: nil,
      waiting_basket_quantity: nil,
      waiting_depot_id: nil,
      waiting_delivery_cycle_id: nil,
      waiting_basket_price_extra: nil,
      waiting_activity_participations_demanded_annually: nil,
      waiting_billing_year_division: nil,
      waiting_membership_started_on: nil,
      waiting_price_reduction_id: nil)
    self.waiting_basket_complement_ids = []
    self.waiting_alternative_depot_ids = []
  end

  def clear_waiting_membership_attributes!(validate: true)
    clear_waiting_membership_attributes
    save!(validate: validate)
  end

  private

  def assign_waiting_price_reduction(membership)
    return unless Current.org.feature?("price_reductions")

    reduction = membership.price_reduction
    return unless reduction&.visible? && !reduction.discarded?

    depot = waiting_depot || membership.depot
    on = Date.current
    gross = waiting_price_reduction_gross
    gross = membership.price_before_reduction if gross.zero?
    return if reduction.skip_reason(
      gross,
      depot: depot,
      year: Current.org.fiscal_year_for(on).year,
      member: self,
      on: on)

    self.waiting_price_reduction = reduction
  end

  def waiting_price_reduction_gross
    return 0 unless waiting_basket_size && waiting_depot

    complements = members_basket_complements.reject(&:marked_for_destruction?).each_with_index.to_h { |comp, index|
      [ index.to_s, { basket_complement_id: comp.basket_complement_id, quantity: comp.quantity } ]
    }
    # Gross before the promotion. A price reduction is applied first.
    pricing = MembershipPricing.new({
      basket_size_id: waiting_basket_size_id,
      basket_quantity: waiting_basket_quantity,
      depot_id: waiting_depot_id,
      delivery_cycle_id: waiting_delivery_cycle_id,
      basket_price_extra: waiting_basket_price_extra,
      members_basket_complements_attributes: complements
    })
    pricing.prices.max.to_d
  end

  def clear_stale_waiting_membership_started_on
    return unless stale_waiting_membership_started_on?
    return if waiting_membership_started_on_change_to_be_saved

    self[:waiting_membership_started_on] = nil
  end

  def set_default_waiting_billing_year_division
    if (waiting_basket_size_id? && !waiting_billing_year_division?)
        || (waiting_billing_year_division? && !waiting_billing_year_division.in?(Current.org.billing_year_divisions))
      self[:waiting_billing_year_division] = Current.org.billing_year_divisions.last
    end
  end

  def set_default_waiting_delivery_cycle
    return unless waiting_basket_size
    return unless waiting_depot
    return if waiting_delivery_cycle_id? || waiting_delivery_cycle.present?

    self.waiting_delivery_cycle = waiting_depot.primary_delivery_cycle
  end

  def waiting_delivery_cycle_must_belong_to_waiting_depot
    return unless waiting_depot && waiting_delivery_cycle_id?
    return if waiting_depot.delivery_cycle_ids.include?(waiting_delivery_cycle_id)

    errors.add(:waiting_delivery_cycle_id, :not_available_for_depot)
  end

  # Activation would skip the cut and only say so afterwards. The admin
  # form has to refuse the selection while the member is still pending or waiting.
  def waiting_price_reduction_card_usable
    return if public_create
    return unless pending? || waiting_for_membership?
    return unless Current.org.feature?("price_reductions")

    reduction = waiting_price_reduction
    return unless reduction&.price_reduction_card_id

    on = waiting_membership_start_on || Date.current
    card = member_cards.reject(&:marked_for_destruction?).find { |member_card|
      member_card.price_reduction_card_id == reduction.price_reduction_card_id
    }
    if card.nil? || !card.complete?
      errors.add(:waiting_price_reduction, :card_required)
    elsif !card.valid_on?(on)
      errors.add(:waiting_price_reduction, :card_expired)
      card.errors.add(:expires_on, :expired)
    end
  end

  def waiting_membership_started_on_required_for_admin_create
    return if public_create
    return if Current.org.waiting_list?
    return unless membership_request?
    return if self[:waiting_membership_started_on].present?

    errors.add(:waiting_membership_started_on, :blank)
  end

  def direct_membership_would_create?
    complete_membership_request? &&
      !(Current.org.waiting_list? && !direct_membership_start_requested?)
  end

  def ensure_complete_membership_request!
    missing_membership_request_attributes.each do |attr|
      errors.add(attr, :blank)
    end
    raise ActiveRecord::RecordInvalid, self if errors.any?
  end

  def missing_membership_request_attributes
    [].tap do |attrs|
      attrs << :waiting_basket_size if !waiting_basket_size_id.to_i.positive?
      attrs << :waiting_depot if !waiting_depot_id?
      attrs << :waiting_delivery_cycle if !waiting_delivery_cycle_id?
      attrs << :waiting_billing_year_division if !waiting_billing_year_division?
    end
  end

  def complete_waiting_list_request_for_inactive_member
    return unless Current.org.waiting_list?
    return unless inactive?
    return unless membership_request?

    missing_membership_request_attributes.each do |attr|
      errors.add(attr, :blank)
    end
  end

  def clear_waiting_started_at_without_membership_request
    return unless active? && shop_depot_id? && waiting_started_at?
    return if membership_request?

    self.waiting_started_at = nil
    self.waiting_basket_quantity = nil
    self.waiting_billing_year_division = nil
    self.waiting_membership_started_on = nil
    self.waiting_price_reduction_id = nil
    self.waiting_promotion_id = nil
  end

  def move_inactive_to_waiting_list
    return unless Current.org.waiting_list?
    return unless inactive?
    return if state_change_to_be_saved&.first == Member::PENDING_STATE
    return unless complete_membership_request?

    self.state = Member::WAITING_STATE
    self.waiting_membership_started_on = nil
    self.waiting_started_at ||= Time.current
    apply_waiting_annual_fee
  end

  def apply_waiting_annual_fee
    if Current.org.annual_fee_support_member_only?
      self.annual_fee = nil
    else
      self.annual_fee ||= Current.org.annual_fee
    end
  end

  def unique_waiting_basket_complement_id
    used_basket_complement_ids = []
    members_basket_complements.each do |mbc|
      if mbc.basket_complement_id.in?(used_basket_complement_ids)
        mbc.errors.add(:basket_complement_id, :taken)
        errors.add(:base, :invalid)
      end
      used_basket_complement_ids << mbc.basket_complement_id
    end
  end
end
