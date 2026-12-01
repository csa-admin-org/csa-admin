# frozen_string_literal: true

class Calendar
  Day = Data.define(
    :date,
    :delivery,
    :special_delivery,
    :activity_ids,
    :baskets_count,
    :shop_orders_count,
    :participants_count
  ) do
    def past? = date < Date.current
    def today? = date.today?
    def coming? = date >= Date.current
    def delivery? = delivery.present?
    def shop?
      return false unless Current.org.feature?("shop")

      special_delivery.present? || (delivery? && delivery.shop_open)
    end
    def activity? = activity_ids.any?
    def busy? = delivery? || special_delivery.present? || activity?
    def event? = coming? && busy?
    def show_baskets? = baskets_count.positive?
    def show_shop? = shop? && shop_orders_count.positive?
    def show_activity? = participants_count.positive?
    def show_counts? = busy? && (show_baskets? || show_shop? || show_activity?)
    def shop_delivery = delivery || special_delivery
  end

  RecapItem = Data.define(:item, :count)
  WeeklyRecap = Data.define(:monday, :basket_sizes, :basket_complements) do
    def baskets_count = basket_sizes.sum(&:count)
    def present? = basket_sizes.any? || basket_complements.any?
  end

  def self.busy_mondays
    dates = [ Delivery.minimum(:date), Delivery.maximum(:date) ]
    if Current.org.feature?("activity")
      dates.push(Activity.minimum(:date), Activity.maximum(:date))
    end
    if Current.org.feature?("shop")
      dates.push(Shop::SpecialDelivery.minimum(:date), Shop::SpecialDelivery.maximum(:date))
    end
    dates.compact!
    return if dates.empty?

    dates.min.beginning_of_week..dates.max.beginning_of_week
  end

  def initialize(today = Date.current)
    monday = today.to_date.beginning_of_week
    @range = monday..monday.next_week.end_of_week
    @shop = Current.org.feature?("shop")
    @activity = Current.org.feature?("activity")
    @deliveries = Delivery.between(@range).index_by(&:date)
    @special_deliveries = @shop ? Shop::SpecialDelivery.between(@range).index_by(&:date) : {}
    @activities_by_date = @activity ? activities_by_date : {}
    @baskets_by_date = baskets_by_date
    @shop_orders_by_date = @shop ? shop_orders_by_date : {}
    @participants_by_date = @activity ? participants_by_date : {}
  end

  def start_on = @range.begin
  def default? = start_on == Date.current.beginning_of_week
  def present? = days.any?(&:busy?)

  def prev_start_on
    start = start_on - 1.week
    start if mondays&.cover?(start)
  end

  def next_start_on
    start = start_on + 1.week
    start if mondays&.cover?(start)
  end

  def days
    @days ||= @range.map { |date| build_day(date) }
  end

  def weeks
    @weeks ||= [ start_on, start_on + 1.week ]
  end

  def weekly_recaps
    @weekly_recaps ||= build_weekly_recaps
  end

  private

  def build_weekly_recaps
    recap_weeks = weeks.filter_map { |monday|
      week_range = Delivery.cweek_range(monday)
      deliveries = @deliveries.select { |date, _| week_range.cover?(date) }.values
      [ monday, deliveries ] if deliveries.size > 1
    }
    return [] if recap_weeks.empty?

    delivery_ids = recap_weeks.flat_map { |_, deliveries| deliveries.map(&:id) }
    size_counts = basket_size_counts_by_delivery(delivery_ids)
    complement_counts = BasketComplementCount.counts_by_delivery(delivery_ids, scope: :active)

    basket_sizes = BasketSize.where(id: size_counts.keys.map(&:last).uniq).ordered.to_a
    basket_complements = BasketComplement.where(id: complement_counts.keys.map(&:last).uniq).ordered.to_a

    recap_weeks.filter_map do |monday, deliveries|
      sizes = basket_sizes.filter_map { |size|
        count = deliveries.sum { |delivery| size_counts[[ delivery.id, size.id ]] }
        RecapItem.new(item: size, count: count) if count.positive?
      }
      complements = basket_complements.filter_map { |complement|
        count = deliveries.sum { |delivery| complement_counts[[ delivery.id, complement.id ]] }
        RecapItem.new(item: complement, count: count) if count.positive?
      }
      recap = WeeklyRecap.new(monday: monday, basket_sizes: sizes, basket_complements: complements)
      recap if recap.present?
    end
  end

  def basket_size_counts_by_delivery(delivery_ids)
    counts = Hash.new(0)
    Basket
      .unscoped
      .active
      .where(delivery_id: delivery_ids)
      .where(quantity: 1..)
      .group(:delivery_id, :basket_size_id)
      .sum(:quantity)
      .each do |key, qty|
        counts[key] = qty.to_i
      end
    counts
  end

  def mondays
    @mondays ||= self.class.busy_mondays
  end

  def build_day(date)
    activity_ids = @activities_by_date.fetch(date, [])
    Day.new(
      date: date,
      delivery: @deliveries[date],
      special_delivery: @special_deliveries[date],
      activity_ids: activity_ids,
      baskets_count: @baskets_by_date[date] || 0,
      shop_orders_count: @shop_orders_by_date[date] || 0,
      participants_count: @participants_by_date[date] || 0)
  end

  def activities_by_date
    Activity.between(@range).pluck(:date, :id).each_with_object(Hash.new { |h, k| h[k] = [] }) { |(date, id), hash|
      hash[date.to_date] << id
    }
  end

  def baskets_by_date
    date_counts(
      Basket.active.between(@range).joins(:delivery).group("deliveries.date").sum(:quantity))
  end

  def participants_by_date
    date_counts(
      ActivityParticipation.not_rejected.between(@range).joins(:activity).group("activities.date").sum(:participants_count))
  end

  def shop_orders_by_date
    records = (@deliveries.values + @special_deliveries.values).index_by { |d| [ d.class.name, d.id ] }
    return {} if records.empty?

    Shop::Order.all_without_cart.where(delivery: records.values)
      .group(:delivery_type, :delivery_id).count
      .each_with_object(Hash.new(0)) { |((type, id), count), hash|
        hash[records[[ type, id ]].date] += count
      }
  end

  def date_counts(grouped)
    grouped.each_with_object({}) { |(date, count), hash|
      hash[date.to_date] = count
    }
  end
end
