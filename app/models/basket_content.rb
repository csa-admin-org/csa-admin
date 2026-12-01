# frozen_string_literal: true

class BasketContent < ApplicationRecord
  UNITS = %w[kg pc]

  include Form

  belongs_to :delivery
  belongs_to :product, class_name: "BasketContent::Product"
  has_one :producer, through: :product
  has_and_belongs_to_many :depots

  scope :basket_size_eq, ->(id) {
    where("EXISTS (SELECT 1 FROM json_each(basket_quantities) WHERE json_each.key = CAST(? AS TEXT))", id.to_i)
  }
  scope :with_positive_quantity_for, ->(basket_size_id) {
    where("json_extract(basket_quantities, '$.' || CAST(? AS TEXT)) > 0", basket_size_id.to_i)
  }
  scope :for_depot, ->(depot) {
    joins(:depots).where(basket_contents_depots: { depot_id: depot })
  }
  scope :with_unit_price, -> { where.not(unit_price: nil) }
  scope :in_kg, -> { where(unit: "kg") }
  scope :in_pc, -> { where(unit: "pc") }
  scope :during_year, ->(year) {
    joins(:delivery)
      .where(deliveries: { date: Current.org.fiscal_year_for(year).range })
  }
  scope :cweek, ->(cweek) { joins(:delivery).merge(Delivery.cweek(cweek)) }

  validates :delivery, presence: true
  validates :unit, inclusion: { in: UNITS }, presence: true
  validate :basket_quantities_structure
  validate :depots_presence
  validates :unit_price, numericality: { greater_than_or_equal_to: 0, allow_nil: true }

  before_validation :set_unit_from_product
  after_commit :update_delivery_basket_content_avg_prices!
  after_commit :sync_product_latest_basket_content!

  def self.duplicate_all(from_delivery_id, to_delivery_id)
    contents = where(delivery_id: from_delivery_id)
    return if contents.none?

    existing_product_ids = where(delivery_id: to_delivery_id).distinct.pluck(:product_id)
    contents = contents.where.not(product_id: existing_product_ids) if existing_product_ids.any?
    return if contents.none?

    transaction do
      contents.includes(:depots).find_each do |content|
        create!(
          product_id: content.product_id,
          unit: content.unit,
          unit_price: content.unit_price,
          delivery_id: to_delivery_id,
          basket_quantities: content.basket_quantities,
          depot_ids: content.depot_ids)
      end
    end
  end

  def self.filled_deliveries
    ids = distinct.pluck(:delivery_id)
    Delivery.where(id: ids).reorder(date: :desc)
  end

  def self.coming_deliveries_missing_contents_from(delivery, after_date: delivery.date)
    delivery_id = delivery.id
    source_product_ids = where(delivery_id: delivery_id).distinct.pluck(:product_id)
    return Delivery.none if source_product_ids.empty?

    complete_delivery_ids = where(product_id: source_product_ids)
      .where(delivery_id: Delivery.where(date: after_date..).where.not(id: delivery_id).select(:id))
      .group(:delivery_id)
      .having("COUNT(DISTINCT product_id) = ?", source_product_ids.size)
      .pluck(:delivery_id)

    Delivery.where(date: after_date..).where.not(id: [ delivery_id, *complete_delivery_ids ])
  end

  def self.filled_deliveries_with_contents_missing_from(delivery)
    delivery_id = delivery.id
    target_product_ids = where(delivery_id: delivery_id).distinct.pluck(:product_id)
    sources = where.not(delivery_id: delivery_id)
    sources = sources.where.not(product_id: target_product_ids) if target_product_ids.any?
    Delivery.where(id: sources.distinct.select(:delivery_id)).reorder(date: :desc)
  end

  def self.closest_delivery(year = nil)
    scope = Delivery.joins(:basket_contents)
    scope = scope.during_year(year) if year
    scope
      .distinct
      .reorder(Arel.sql("ABS(julianday(deliveries.date) - julianday(date('now')))"))
      .first
  end

  def self.ransackable_scopes(_auth_object = nil)
    %i[basket_size_eq during_year cweek]
  end

  def self.basket_size_ids_percentages_pro_rated(basket_sizes = BasketSize.paid.reorder(:id))
    basket_sizes = basket_sizes.to_a
    percentages = basket_percentages_pro_rated(basket_sizes)
    basket_sizes.map.with_index { |basket_size, i| [ basket_size.id, percentages[i] ] }.to_h
  end

  def self.basket_size_ids_percentages_even(basket_sizes = BasketSize.paid.reorder(:id))
    basket_sizes = basket_sizes.to_a
    percentages = basket_percentages_even(basket_sizes)
    basket_sizes.map.with_index { |basket_size, i| [ basket_size.id, percentages[i] ] }.to_h
  end

  class << self
    private

    def depot_ids_for_counts(records)
      if records.all? { |record| record.association(:depots).loaded? }
        return records.to_h { |record| [ record.id, record.depot_ids.uniq ] }
      end

      ids = Hash.new { |hash, key| hash[key] = [] }
      joins(:depots)
        .where(id: records.map(&:id))
        .pluck("basket_contents.id", "depots.id")
        .each { |content_id, depot_id| ids[content_id] << depot_id }
      records.each { |record| ids[record.id] }
      ids
    end

    def basket_counts_by_delivery_and_depot(records)
      grouped = Basket.active
        .unscope(:order)
        .where(delivery_id: records.map(&:delivery_id).uniq)
        .group(:delivery_id, :depot_id, :basket_size_id)
        .sum(:quantity)

      grouped.each_with_object({}) do |((delivery_id, depot_id, basket_size_id), quantity), counts|
        delivery_counts = counts[delivery_id.to_i] ||= {}
        size_counts = delivery_counts[depot_id.to_i] ||= {}
        size_counts[basket_size_id.to_i] = quantity
      end
    end

    def basket_percentages_pro_rated(basket_sizes)
      total_prices = basket_sizes.sum(&:price)
      percentages = basket_sizes.map do |basket_size|
        ((basket_size.price / total_prices.to_f) * 100).round
      end
      ensure_percentages_total_100(percentages, basket_sizes)
    end

    def basket_percentages_even(basket_sizes)
      percentages = basket_sizes.map do
        (100 / basket_sizes.length.to_f).round
      end
      ensure_percentages_total_100(percentages, basket_sizes)
    end

    def ensure_percentages_total_100(percentages, basket_sizes)
      return percentages if percentages.empty?

      highest_price_index = basket_sizes.index(basket_sizes.max_by(&:price))
      lowest_price_index = basket_sizes.index(basket_sizes.min_by(&:price))
      until percentages.sum == 100
        if percentages.sum < 100
          percentages[highest_price_index] += 1
        else
          percentages[lowest_price_index] -= 1
        end
      end
      percentages
    end
  end

  # --- Quantity accessors (computed from basket_quantities hash) ---

  def basket_size_ids
    (basket_quantities || {}).keys.map(&:to_i)
  end

  def basket_sizes
    @basket_sizes ||= BasketSize.reorder(:id).where(id: basket_size_ids)
  end

  def basket_quantity(basket_size)
    id = basket_size.respond_to?(:id) ? basket_size.id : basket_size
    (basket_quantities || {})[id.to_s]&.to_f || 0
  end

  def basket_size_ids_quantity(basket_size)
    qty = basket_quantity(basket_size)
    case unit
    when "kg" then basket_quantity_in_grams(basket_size)
    when "pc" then qty.to_i
    end
  end

  def baskets_count(basket_size)
    id = basket_size.respond_to?(:id) ? basket_size.id : basket_size
    baskets_counts_hash[id.to_i] || 0
  end

  # Allow external preloading of basket counts to avoid N+1 queries
  # (e.g. in XLSX export where all contents share the same delivery)
  def baskets_counts_hash=(hash)
    @baskets_counts_hash = hash
  end

  # One grouped sum for a CSV batch. Counts match #baskets_counts_hash:
  # active basket quantities at each content's depots, for that delivery.
  def self.assign_baskets_counts!(contents)
    records = Array(contents)
    return records if records.empty?

    depot_ids = depot_ids_for_counts(records)
    counts = basket_counts_by_delivery_and_depot(records)
    records.each do |record|
      totals = {}
      depot_ids[record.id].each do |depot_id|
        (counts.dig(record.delivery_id, depot_id) || {}).each do |size_id, quantity|
          totals[size_id] = totals.fetch(size_id, 0) + quantity
        end
      end
      record.baskets_counts_hash = totals
    end
    records
  end

  def unit
    self[:unit] || product&.unit
  end

  def quantity
    exact_quantity.round(3)
  end

  def exact_quantity
    case unit
    when "kg" then exact_quantity_in_grams / 1000.0
    else basket_size_ids.sum { |id| basket_quantity(id) * baskets_count(id) }
    end
  end

  def total_quantity
    case unit
    when "kg" then (exact_quantity_in_grams / 100.0).ceil / 10.0
    when "pc" then exact_quantity.to_i
    else 0
    end
  end

  def basket_percentage(basket_size)
    quantities = basket_size_ids.map { |id| basket_quantity(id) }
    total = quantities.sum
    return 0 if total.zero?

    id = basket_size.respond_to?(:id) ? basket_size.id : basket_size
    qty = basket_quantity(id)
    (qty / total * 100).round
  end

  def basket_size_ids_quantities
    basket_size_ids.map { |bs| [ bs, basket_size_ids_quantity(bs) ] }.to_h
  end

  def basket_size_ids_percentages
    basket_size_ids.map { |bs| [ bs, basket_percentage(bs) ] }.to_h
  end

  def basket_size_ids_percentages_pro_rated
    self.class.basket_size_ids_percentages_pro_rated(default_basket_sizes)
  end

  def basket_size_ids_percentages_even
    self.class.basket_size_ids_percentages_even(default_basket_sizes)
  end

  def basket_size_ids_quantities=(quantities)
    effective_unit = product&.unit || unit
    self.basket_quantities = (quantities || {}).each_with_object({}) do |(id, val), h|
      quantity = numeric_quantity(val)
      next if quantity.nil? || quantity.zero?

      h[id.to_s] = case effective_unit
      when "kg" then quantity / 1000.0
      when "pc" then quantity.to_i
      end
    end
  end

  def price_for(basket_size, depot)
    return unless depots.include?(depot)

    basket_quantity(basket_size).to_f * unit_price
  end

  def can_update?
    delivery.date >= 6.months.ago
  end

  def can_destroy?
    delivery.date >= 6.months.ago
  end

  private

  def basket_quantity_in_grams(basket_size)
    (BigDecimal(basket_quantity(basket_size).to_s) * 1000).round
  end

  def exact_quantity_in_grams
    basket_size_ids.sum { |id| basket_quantity_in_grams(id) * baskets_count(id) }
  end

  def baskets_counts_hash
    @baskets_counts_hash ||=
      if delivery
        delivery.baskets.active
          .where(depot_id: depot_ids)
          .group(:basket_size_id)
          .sum(:quantity)
      else
        {}
      end
  end

  def default_basket_sizes
    @default_basket_sizes ||= BasketSize.paid.reorder(:id)
  end

  def basket_quantities_structure
    return if basket_quantities.blank?

    errors.add(:basket_quantities, :invalid) unless basket_quantity_ids_valid? && basket_quantity_values_valid?
  end

  def basket_quantity_ids_valid?
    ids = basket_quantities.keys.map { |id| Integer(id, exception: false) }
    ids.all? && ids.uniq.size == ids.size && BasketSize.paid.where(id: ids).count == ids.size
  end

  def basket_quantity_values_valid?
    basket_quantities.values.all? { |value| numeric_quantity(value)&.positive? }
  end

  def numeric_quantity(value)
    Float(value, exception: false)
  end

  def depots_presence
    # Reload association to prevent stale cache issues that can cause random
    # "depots cannot be empty" errors in production server instances
    depots.reload if persisted? && depots.loaded?
    errors.add(:depots, :blank) if depots.empty?
  end

  def update_delivery_basket_content_avg_prices!
    delivery_ids = [ delivery_id ]
    delivery_ids << delivery_id_before_last_save if saved_change_to_delivery_id?

    Delivery.where(id: delivery_ids.compact.uniq).find_each(&:update_basket_content_avg_prices!)
  end

  def sync_product_latest_basket_content!
    product.sync_latest_basket_content!
  end

  def set_unit_from_product
    self.unit = product.unit if product
  end
end
