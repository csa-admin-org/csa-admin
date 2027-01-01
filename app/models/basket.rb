# frozen_string_literal: true

class Basket < ApplicationRecord
  include Content
  include HasDescription
  include HasState
  include Overridable
  include Shifting

  has_states :normal, :absent, :trial, :forced

  default_scope { joins(:delivery).order(deliveries: { date: :asc }) }

  belongs_to :membership, touch: true
  belongs_to :delivery
  belongs_to :basket_size
  belongs_to :depot
  belongs_to :absence, optional: true
  has_one :member, through: :membership
  has_many :baskets_basket_complements, -> { ordered }, dependent: :destroy
  has_many :complements,
    source: :basket_complement,
    through: :baskets_basket_complements

  accepts_nested_attributes_for :baskets_basket_complements, allow_destroy: true

  attr_accessor :skip_add_complements, :member_updating

  before_validation :set_prices
  before_save :set_quantity_to_zero_when_basket_size_not_delivered
  before_create :add_complements
  before_create :set_calculated_price_extra
  before_update :set_calculated_price_extra

  scope :current_year, -> { joins(:delivery).merge(Delivery.current_year) }
  scope :current_and_future_year, -> { joins(:delivery).merge(Delivery.current_and_future_year) }
  scope :during_year, ->(year) { joins(:delivery).merge(Delivery.during_year(year)) }
  scope :past, -> { joins(:delivery).merge(Delivery.past) }
  scope :coming, -> { joins(:delivery).merge(Delivery.coming) }
  scope :between, ->(range) { joins(:delivery).merge(Delivery.between(range)) }
  scope :billable, -> { where(billable: true) }
  scope :not_billable, -> { where(billable: false) }
  scope :deliverable, -> { active.filled }
  scope :active, -> { where(state: %i[normal trial forced]) }
  scope :definitely_absent, -> { absent.where.not(absence_id: nil) }
  scope :provisionally_absent, -> { absent.where(absence_id: nil) }
  scope :absent_or_forced, -> { where(state: %i[absent forced]) }
  scope :not_absent, -> { where.not(state: :absent) }
  scope :not_trial, -> { where.not(state: :trial) }
  scope :not_forced, -> { where.not(state: :forced) }
  scope :filled, -> {
    left_outer_joins(:baskets_basket_complements)
      .where("baskets.quantity > 0 OR baskets_basket_complements.quantity > 0")
  }
  scope :countable, -> { billable.filled.distinct }

  def self.ransackable_scopes(_auth_object = nil)
    super + %i[during_year]
  end

  validates :basket_size_price, numericality: { greater_than_or_equal_to: 0 }, presence: true
  validates :price_extra, numericality: true, presence: true
  validates :delivery_cycle_price, numericality: { greater_than_or_equal_to: 0 }, presence: true
  validates :quantity, numericality: { greater_than_or_equal_to: 0 }, presence: true
  validates :depot_price, numericality: { greater_than_or_equal_to: 0 }, presence: true
  validate :unique_basket_complement_id
  validate :delivery_must_be_in_membership_period

  def self.complement_count(complement)
    joins(:baskets_basket_complements)
      .where(baskets_basket_complements: { basket_complement_id: complement.id })
      .sum("baskets_basket_complements.quantity")
  end

  def description(public_name: false)
    [
      basket_description(public_name: public_name),
      complements_description(public_name: public_name)
    ].compact.join(" + ").presence || "–"
  end

  def basket_description(public_name: false)
    describe(basket_size, quantity, public_name: public_name) if basket_size
  end

  def complements_description(public_name: false)
    baskets_basket_complements
      .map { |bc| bc.description(public_name: public_name) }
      .compact.to_sentence.presence
  end

  def complements_price
    baskets_basket_complements.reject(&:marked_for_destruction?).sum { |bbc|
      bbc.quantity.to_i * bbc.price
    }
  end

  def config
    {
      "basket_size_id" => basket_size_id,
      "basket_size_price" => basket_size_price.to_f,
      "price_extra" => price_extra.to_f,
      "quantity" => quantity,
      "depot_id" => depot_id,
      "depot_price" => depot_price.to_f,
      "delivery_cycle_price" => delivery_cycle_price.to_f,
      "complements" => baskets_basket_complements.sort_by(&:basket_complement_id).map { |bbc|
        { "basket_complement_id" => bbc.basket_complement_id, "quantity" => bbc.quantity, "price" => bbc.price.to_f }
      }
    }
  end

  def empty?
    complements = baskets_basket_complements
    extra = if complements.loaded?
      complements.sum { |bbc| bbc.quantity.to_i }
    else
      complements.sum(:quantity)
    end
    (quantity.to_i + extra).zero?
  end

  def deliverable?
    (normal? || trial? || forced?) && !empty?
  end

  def provisionally_absent?
    absent? && absence_id.nil?
  end

  def can_update?
    membership.can_update? && (billable? || can_only_be_shifted?)
  end

  def can_member_update?
    return false if absent? || shifted?
    return false unless Current.org.basket_update_limit_in_days
    return false unless delivery.date >= Current.org.basket_update_limit_in_days.days.from_now

    can_member_update_depot? || can_member_update_complements?
  end

  def can_member_update_depot?
    membership.can_member_update_depot?
  end

  def can_member_update_complements?
    return false unless Current.org.membership_complements_update_allowed?

    if delivery.basket_complements.loaded?
      delivery.basket_complements.any?(&:visible?)
    else
      delivery.basket_complements.visible.exists?
    end
  end

  def member_update!(params)
    raise "update not allowed" unless can_member_update?

    apply_member_update!(params.to_h.symbolize_keys)
  end

  def can_force?
    provisionally_absent? && !billable?
  end

  def can_unforce?
    forced? && !shifted?
  end

  def can_member_force?
    provisionally_absent?
      && Current.org.within_absence_notice_period?(delivery.date)
      && membership.absences_included_reminded?
  end

  def prepare_for_preview!
    set_prices
    set_quantity_to_zero_when_basket_size_not_delivered
    add_preview_complements
    set_calculated_price_extra
  end

  def recalculate_price_extra
    set_calculated_price_extra
  end

  def write_calculated_price_extra!
    update_columns(
      calculated_price_extra: calculate_price_extra,
      updated_at: Time.current)
  end

  def self.price_extra_includes
    if Current.org.basket_price_extra_dynamic_pricing?
      [ :baskets_basket_complements, :basket_size, { membership: :delivery_cycle } ]
    else
      [ :baskets_basket_complements, :membership ]
    end
  end

  private

  def apply_member_update!(params)
    assign_member_depot!(params) if params.key?(:depot_id)

    self.member_updating = true
    transaction do
      update!(params)
      sync_basket_override!
    end
  ensure
    self.member_updating = false
  end

  def assign_member_depot!(params)
    raise "update not allowed" unless can_member_update_depot?

    depot = membership.find_member_updatable_depot!(
      params[:depot_id],
      extra_depot_id: depot_id)
    params[:depot_id] = depot.id
    params[:depot_price] = depot.price
  end

  def add_complements
    return if skip_add_complements

    subscribed_ids =
      if membership.association(:memberships_basket_complements).loaded?
        membership.memberships_basket_complements.reject(&:marked_for_destruction?).map(&:basket_complement_id)
      else
        membership.subscribed_basket_complement_ids
      end
    return if subscribed_ids.empty?

    complement_ids = delivery.basket_complement_ids & subscribed_ids
    return if complement_ids.empty?

    membership
      .memberships_basket_complements
      .includes(:delivery_cycle)
      .where(basket_complement_id: complement_ids).each do |mbc|
        next if mbc.delivery_cycle && !mbc.delivery_cycle.include_delivery?(delivery)

        baskets_basket_complements.build(mbc.attributes.slice(*%w[
          basket_complement_id
          quantity
          price
        ]))
      end
  end

  def add_preview_complements
    unless skip_add_complements
      delivery_complement_ids = delivery.basket_complements.map(&:id)
      membership.memberships_basket_complements.each do |mbc|
        next unless delivery_complement_ids.include?(mbc.basket_complement_id)
        next if mbc.delivery_cycle_id && !mbc.delivery_cycle.include_delivery?(delivery)

        baskets_basket_complements.build(
          basket_complement: mbc.basket_complement,
          quantity: mbc.quantity,
          price: mbc.price)
      end
    end
    association(:baskets_basket_complements).loaded!
  end

  def set_prices
    self.basket_size_price ||= calculate_default_basket_size_price
    self.depot_price ||= depot&.price
    self.delivery_cycle_price ||= membership.delivery_cycle&.price
  end

  # Quantity 0 means the member receives only complements without an actual basket.
  def set_quantity_to_zero_when_basket_size_not_delivered
    return unless basket_size

    if complements_only_basket?
      self.quantity = 0
    elsif new_record? && !basket_size.delivered_on?(delivery)
      self.quantity = 0
    end
  end

  def complements_only_basket?
    basket_size.complements_only? && basket_size_price.zero?
  end

  def unique_basket_complement_id
    used_basket_complement_ids = []
    baskets_basket_complements.each do |bbc|
      if bbc.basket_complement_id.in?(used_basket_complement_ids)
        bbc.errors.add(:basket_complement_id, :taken)
        errors.add(:base, :invalid)
      end
      used_basket_complement_ids << bbc.basket_complement_id
    end
  end

  def delivery_must_be_in_membership_period
    if delivery && membership && !delivery.date.in?(membership.period)
      errors.add(:delivery, :exclusion)
    end
  end

  def calculate_default_basket_size_price
    delivery&.basket_size_price_for(basket_size&.price) || basket_size&.price
  end

  def set_calculated_price_extra
    self.calculated_price_extra = calculate_price_extra
  end

  def calculate_price_extra
    return 0 unless billable?
    return 0 if price_extra.zero?
    return 0 if basket_size_price.zero? && complements_price.zero?

    Current.org.calculate_basket_price_extra(
      price_extra,
      basket_size_price,
      basket_size_id,
      complements_price,
      Current.org.deliveries_count(membership.fy_year),
      **price_extra_cycle)
  end

  def price_extra_cycle
    return {} unless Current.org.basket_price_extra_dynamic_pricing?

    { delivery_cycle: membership.delivery_cycle, basket_size: basket_size }
  end
end
