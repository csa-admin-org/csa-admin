# frozen_string_literal: true

class BasketComplementCount
  def self.all(delivery, scope: nil)
    BasketComplement
      .all
      .map { |c| new(c, delivery, scope: scope) }
      .select { |c| c.count.positive? }
  end

  def self.counts_by_delivery(delivery_ids, scope: nil)
    return Hash.new(0) if delivery_ids.is_a?(Array) && delivery_ids.empty?

    scope ||= Current.org.delivery_basket_count_scope
    counts = Hash.new(0)

    Basket
      .unscoped
      .public_send(scope)
      .where(delivery_id: delivery_ids)
      .joins(:baskets_basket_complements)
      .where(baskets_basket_complements: { quantity: 1.. })
      .group("baskets.delivery_id", "baskets_basket_complements.basket_complement_id")
      .sum("baskets_basket_complements.quantity")
      .each do |key, qty|
        qty = qty.to_i
        counts[key] += qty if qty.positive?
      end

    if Current.org.feature?("shop") && scope != :absent
      Shop::Order
        .all_without_cart
        .where(delivery_type: "Delivery", delivery_id: delivery_ids)
        .joins(items: :product_variant)
        .where.not(shop_product_variants: { basket_complement_id: nil })
        .group("shop_orders.delivery_id", "shop_product_variants.basket_complement_id")
        .sum("shop_order_items.quantity")
        .each do |key, qty|
          qty = qty.to_i
          counts[key] += qty if qty.positive?
        end
    end

    counts
  end

  def self.used_in_fiscal_years(fiscal_years, scope: nil)
    fiscal_years = Array(fiscal_years).compact.uniq
    return BasketComplement.none if fiscal_years.empty?

    scope ||= Current.org.delivery_basket_count_scope
    fy_delivery_ids = fiscal_years.map { |fy| Delivery.unscoped.during_year(fy.year) }.reduce(:or).select(:id)

    baskets = Basket.unscoped.public_send(scope).where(delivery_id: fy_delivery_ids)
    shop_orders =
      if Current.org.feature?("shop") && scope != :absent
        Shop::Order.all_without_cart.where(delivery_type: "Delivery", delivery_id: fy_delivery_ids)
      else
        Shop::Order.none
      end

    BasketComplement.for(baskets, shop_orders)
  end

  def initialize(complement, delivery, scope: nil)
    @complement = complement
    @delivery = delivery
    @scope = scope || :active
  end

  def title
    @complement
  end

  def memberships_count
    @memberships_count ||=
      @delivery.baskets.send(@scope).complement_count(@complement).to_i
  end

  def shop_orders_count
    return 0 unless Current.org.feature?("shop")
    return 0 if @scope == :absent

    @shop_orders_count ||=
      @delivery.shop_orders.all_without_cart.complement_count(@complement).to_i
  end

  def count
    memberships_count + shop_orders_count
  end
end
