# frozen_string_literal: true

require "test_helper"

class BasketCountsTest < ActiveSupport::TestCase
  test "sum_shop_orders only counts orders for the selected depots" do
    travel_to "2024-04-01"
    delivery = deliveries(:monday_1)

    create_shop_order(
      member: members(:bob),
      delivery: delivery,
      depot: depots(:farm))

    create_shop_order(
      member: members(:anna),
      delivery: delivery,
      depot: depots(:home))

    assert_equal 1, BasketCounts.new(delivery, [ farm_id ]).sum_shop_orders
    assert_equal 1, BasketCounts.new(delivery, [ home_id ]).sum_shop_orders
    assert_equal 0, BasketCounts.new(delivery, [ bakery_id ]).sum_shop_orders
    assert_equal 2, BasketCounts.new(delivery, [ farm_id, home_id ]).sum_shop_orders
  end

  test "delivery absent basket counts include depots with only absent baskets" do
    travel_to "2024-04-01"
    delivery = deliveries(:monday_1)

    baskets(:anna_1).update_column(:state, "absent")
    delivery.reload

    assert_equal 1, delivery.basket_counts(scope: :absent).all.sum(&:count)
  end

  test "delivery counts exclude absent baskets and their complements by default" do
    delivery = absent_basket_with_complement

    assert_equal 2, delivery.basket_counts.sum
    assert_nil delivery.basket_counts.all.find { |count| count.depot_id == depots(:bakery).id }
    assert_nil cheese_count(delivery)

    assert_equal 2, delivery.basket_counts(scope: :absent).sum
    assert_equal 3, delivery.basket_complement_counts(scope: :absent).sum(&:count)
  end

  test "delivery counts include absent baskets and their complements when enabled" do
    Current.org.update!(delivery_basket_counts_include_absences: true)
    delivery = absent_basket_with_complement

    assert_equal 4, delivery.basket_counts.sum
    assert_equal 2, delivery.basket_counts.all.find { |count| count.depot_id == depots(:bakery).id }.count
    assert_equal 3, cheese_count(delivery)
    assert_equal 2, delivery.basket_counts(scope: :absent).sum
  end

  test "complement totals are whole numbers" do
    travel_to "2024-04-01"
    delivery = deliveries(:monday_1)
    count = delivery.basket_complement_counts.find { |c| c.title == basket_complements(:bread) }

    assert_instance_of Integer, count.shop_orders_count
    assert_instance_of Integer, count.count
    assert_equal 1, count.count
  end

  test "the absence counts setting does nothing while the absence feature is off" do
    Current.org.update!(
      delivery_basket_counts_include_absences: true,
      features: Current.org.features - [ :absence ])
    delivery = absent_basket_with_complement

    assert_equal :active, Current.org.delivery_basket_count_scope
    assert_equal 2, delivery.basket_counts.sum
    assert_nil cheese_count(delivery)
  end

  test "counts_by_delivery combines basket complements and non-cart shop orders" do
    travel_to "2024-04-01"
    monday = deliveries(:monday_1)
    thursday = deliveries(:thursday_1)
    bread = basket_complements(:bread)
    create_shop_order(
      member: members(:bob),
      delivery: thursday,
      state: "cart",
      items_attributes: {
        "0" => {
          product_id: shop_products(:bread).id,
          product_variant_id: shop_product_variants(:bread_500).id,
          quantity: 5
        }
      })

    counts = BasketComplementCount.counts_by_delivery([ monday.id, thursday.id ])

    assert_equal 1, counts[[ monday.id, bread.id ]]
    assert_equal 1, counts[[ thursday.id, bread.id ]]
    assert_equal 0, counts[[ monday.id, basket_complements(:eggs).id ]]
    assert_empty BasketComplementCount.counts_by_delivery([])

    org(features: Current.org.features - [ :shop ])
    counts_without_shop = BasketComplementCount.counts_by_delivery([ monday.id, thursday.id ])

    assert_equal 0, counts_without_shop[[ monday.id, bread.id ]]
    assert_equal 1, counts_without_shop[[ thursday.id, bread.id ]]
  end

  test "used_in_fiscal_years returns complements used in those fiscal years only" do
    travel_to "2024-04-01"
    bread, cheese, eggs = basket_complements(:bread, :cheese, :eggs)
    deliveries(:thursday_2).basket_complements << cheese
    baskets(:jane_2).update!(
      baskets_basket_complements_attributes: {
        "0" => { basket_complement_id: cheese.id, quantity: 1 }
      })
    BasketsBasketComplement.new(
      basket: baskets(:john_past_1),
      basket_complement: eggs,
      quantity: 1,
      price: eggs.price).save!(validate: false)

    fy_2023 = Current.org.fiscal_year_for(2023)
    fy_2024 = Current.org.fiscal_year_for(2024)

    assert_equal [ bread, cheese ], BasketComplementCount.used_in_fiscal_years([ fy_2024 ]).to_a
    assert_equal [ eggs ], BasketComplementCount.used_in_fiscal_years([ fy_2023 ]).to_a
    assert_equal [ bread, cheese, eggs ], BasketComplementCount.used_in_fiscal_years([ fy_2023, fy_2024 ]).to_a
    assert_empty BasketComplementCount.used_in_fiscal_years([])
  end

  private

  def absent_basket_with_complement
    travel_to "2024-04-01"
    delivery = deliveries(:monday_1)
    complement = basket_complements(:cheese)
    delivery.basket_complements << complement
    baskets(:anna_1).update!(
      quantity: 2,
      baskets_basket_complements_attributes: {
        "0" => { basket_complement_id: complement.id, quantity: 3 }
      })
    baskets(:anna_1).update_column(:state, "absent")
    delivery.reload
  end

  def cheese_count(delivery)
    delivery.basket_complement_counts.find { |count| count.title == basket_complements(:cheese) }&.count
  end
end
