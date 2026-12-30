# frozen_string_literal: true

require "test_helper"

class MembershipPricingTest < ActiveSupport::TestCase
  def setup
    travel_to "2024-01-01"
  end

  def pricing(params = {}, promotion = nil)
    MembershipPricing.new(params, promotion: promotion)
  end

  test "with no params" do
    assert_equal [ 0 ], pricing.prices
  end

  test "member creation form simple pricing" do
    assert_not pricing.present?

    pricing = pricing(waiting_depot_id: farm_id)
    assert_not pricing.present?
  end

  test "member creation form with basket size and depot prices" do
    pricing = pricing(waiting_basket_size_id: small_id)
    assert_equal [ 100, 200 ], pricing.prices

    pricing = pricing(waiting_basket_size_id: medium_id)
    assert_equal [ 200, 400 ], pricing.prices

    pricing = pricing(waiting_depot_id: bakery_id)
    assert_equal [ 40, 80 ], pricing.prices

    pricing = pricing(waiting_depot_id: home_id)
    assert_equal [ 90, 180 ], pricing.prices

    pricing = pricing(waiting_basket_size_id: small_id, waiting_depot_id: bakery_id)
    assert_equal [ 140, 280 ], pricing.prices

    pricing = pricing(waiting_basket_size_id: small_id, waiting_depot_id: home_id)
    assert_equal [ 190, 380 ], pricing.prices

    pricing = pricing(waiting_basket_size_id: medium_id, waiting_depot_id: home_id)
    assert_equal [ 290, 580 ], pricing.prices
  end

  test "member creation form with price_extra" do
    pricing = pricing(waiting_basket_size_id: small_id, waiting_basket_price_extra: "2")
    assert_equal [ 120, 240 ], pricing.prices
  end

  test "member creation form with multiple delivery cycles" do
    cycle = delivery_cycles(:all)
    cycle.update!(depots: [ depots(:farm) ])

    pricing = pricing(waiting_basket_size_id: small_id)
    assert_equal [ 100, 200 ], pricing.prices

    pricing = pricing(waiting_basket_size_id: small_id, waiting_depot_id: home_id)
    assert_equal [ 190 ], pricing.prices

    pricing = pricing(waiting_basket_size_id: small_id, waiting_depot_id: farm_id)
    assert_equal [ 100, 200 ], pricing.prices

    pricing = pricing(
      waiting_basket_size_id: small_id,
      waiting_depot_id: farm_id,
      waiting_delivery_cycle_id: cycle.id)
    assert_equal [ 200 ], pricing.prices
  end

  test "member creation form with multiple delivery cycles price" do
    delivery_cycles(:all).update!(price: 5)

    pricing = pricing(
      waiting_basket_size_id: small_id,
      waiting_delivery_cycle_id: mondays_id)
    assert_equal [ 100 ], pricing.prices

    pricing = pricing(
      waiting_basket_size_id: small_id,
      waiting_delivery_cycle_id: all_id)
    assert_equal [ 300 ], pricing.prices
  end

  test "member creation form with multiple delivery cycles (absences included)" do
    delivery_cycles(:mondays).update!(absences_included_annually: 2)

    pricing = pricing(
      waiting_basket_size_id: small_id,
      waiting_delivery_cycle_id: thursdays_id)
    assert_equal [ 100 ], pricing.prices

    pricing = pricing(
      waiting_basket_size_id: small_id,
      waiting_delivery_cycle_id: mondays_id)
    assert_equal [ 80 ], pricing.prices
  end

  test "member creation form with multiple delivery cycles (absences included) and complements" do
    basket_complements(:eggs)
      .update!(current_deliveries: Delivery.current_year.limit(2))
    delivery_cycles(:mondays).update!(absences_included_annually: 2)

    pricing = pricing(
      members_basket_complements_attributes: {
        "0" => { basket_complement_id: eggs_id, quantity: 1 }
      })
    assert_equal [ 0, 60 ], pricing.prices

    pricing = pricing(
      waiting_delivery_cycle_id: thursdays_id,
      members_basket_complements_attributes: {
        "0" => { basket_complement_id: eggs_id, quantity: 1 }
      })
    assert_equal [ 60 ], pricing.prices

    pricing = pricing(
      waiting_delivery_cycle_id: mondays_id,
      members_basket_complements_attributes: {
        "0" => { basket_complement_id: eggs_id, quantity: 1 }
      })
    assert_equal [ 0 ], pricing.prices
  end

  test "member creation form complements pricing" do
    pricing = pricing(
      waiting_delivery_cycle_id: thursdays_id,
      members_basket_complements_attributes: {
        "0" => { basket_complement_id: bread_id, quantity: 1 }
      })
    assert_equal [ 40 ], pricing.prices

    pricing = pricing(
      waiting_delivery_cycle_id: thursdays_id,
      members_basket_complements_attributes: {
        "0" => { basket_complement_id: eggs_id, quantity: 1 }
      })
    assert_equal [ 60 ], pricing.prices

    pricing = pricing(
      waiting_delivery_cycle_id: thursdays_id,
      members_basket_complements_attributes: {
        "0" => { basket_complement_id: bread_id, quantity: 1 },
        "2" => { basket_complement_id: eggs_id, quantity: 1 }
      })
    assert_equal [ 100 ], pricing.prices
  end

  test "member creation form with activity_participations_demanded_annually" do
    org(
      activity_participations_form_min: 0,
      activity_participations_form_max: 10,
      activity_price: 50)

    basket_sizes(:small).update!(activity_participations_demanded_annually: 2)
    basket_complements(:bread).update!(activity_participations_demanded_annually: 1)

    pricing = pricing(
      waiting_delivery_cycle_id: thursdays_id,
      waiting_basket_size_id: small_id,
      members_basket_complements_attributes: {
        "0" => { basket_complement_id: bread_id, quantity: 1 }
      })
    assert_equal [ 140 ], pricing.prices

    pricing = pricing(
      waiting_delivery_cycle_id: thursdays_id,
      waiting_basket_size_id: small_id,
      members_basket_complements_attributes: {
        "0" => { basket_complement_id: bread_id, quantity: 1 }
      },
      waiting_activity_participations_demanded_annually: 5)
    assert_equal [ 140 - (5 - 2 - 1) * 50 ], pricing.prices

    pricing = pricing(
      waiting_delivery_cycle_id: thursdays_id,
      waiting_basket_size_id: small_id,
      members_basket_complements_attributes: {
        "0" => { basket_complement_id: bread_id, quantity: 1 }
      },
      waiting_activity_participations_demanded_annually: 0)
    assert_equal [ 140 + (2 + 1) * 50 ], pricing.prices
  end

  # -----------------------
  # Membership renewal form
  # -----------------------

  test "membership renewal form simple pricing" do
    assert_not pricing.present?

    pricing = pricing(depot_id: farm_id)
    assert_not pricing.present?
  end

  test "membership renewal form with basket size and depot prices" do
    pricing = pricing(basket_size_id: small_id)
    assert_equal [ 100, 200 ], pricing.prices

    pricing = pricing(basket_size_id: medium_id)
    assert_equal [ 200, 400 ], pricing.prices

    pricing = pricing(depot_id: bakery_id)
    assert_equal [ 40, 80 ], pricing.prices

    pricing = pricing(depot_id: home_id)
    assert_equal [ 90, 180 ], pricing.prices

    pricing = pricing(basket_size_id: small_id, depot_id: bakery_id)
    assert_equal [ 140, 280 ], pricing.prices

    pricing = pricing(basket_size_id: small_id, depot_id: home_id)
    assert_equal [ 190, 380 ], pricing.prices

    pricing = pricing(basket_size_id: medium_id, depot_id: home_id)
    assert_equal [ 290, 580 ], pricing.prices
  end

  test "membership renewal form with price_extra" do
    pricing = pricing(basket_size_id: small_id, basket_price_extra: "2")
    assert_equal [ 120, 240 ], pricing.prices
  end

  test "dynamic price extra estimate matches billing for a bi-weekly cycle" do
    stub_cycle_deliveries_count(delivery_cycles(:mondays), 33)
    stub_cycle_deliveries_count(delivery_cycles(:thursdays), 17)
    Current.reset
    org(
      features: [ :basket_price_extra ],
      basket_price_extra_dynamic_pricing: "{{ extra | times: delivery_cycle_deliveries_count }}")
    size = basket_sizes(:small)
    cycle = delivery_cycles(:thursdays)
    membership = memberships(:jane)
    membership.update_columns(basket_size_id: size.id, basket_size_price: size.price, basket_price_extra: 2)
    basket = membership.baskets.billable.first
    basket.update!(price_extra: 2, basket_size: size, basket_size_price: size.price)

    quoted = pricing(
      basket_size_id: size.id,
      delivery_cycle_id: cycle.id,
      depot_id: membership.depot_id,
      basket_price_extra: 2)
    without_extra = pricing(
      basket_size_id: size.id,
      delivery_cycle_id: cycle.id,
      depot_id: membership.depot_id)

    assert_equal 34.0, basket.reload.calculated_price_extra
    assert_not_equal 33.0, basket.calculated_price_extra
    assert_equal [ without_extra.prices.first + 17 * basket.calculated_price_extra ], quoted.prices
  end

  test "membership renewal form with multiple delivery cycles" do
    cycle = delivery_cycles(:all)
    cycle.update!(depots: [ depots(:farm) ])

    pricing = pricing(basket_size_id: small_id)
    assert_equal [ 100, 200 ], pricing.prices

    pricing = pricing(basket_size_id: small_id, depot_id: home_id)
    assert_equal [ 190 ], pricing.prices

    pricing = pricing(basket_size_id: small_id, depot_id: farm_id)
    assert_equal [ 100, 200 ], pricing.prices

    pricing = pricing(
      basket_size_id: small_id,
      depot_id: farm_id,
      delivery_cycle_id: cycle.id)
    assert_equal [ 200 ], pricing.prices
  end

  test "membership renewal form with multiple delivery cycles price" do
    delivery_cycles(:all).update!(price: 5)

    pricing = pricing(
      basket_size_id: small_id,
      delivery_cycle_id: mondays_id)
    assert_equal [ 100 ], pricing.prices

    pricing = pricing(
      basket_size_id: small_id,
      delivery_cycle_id: all_id)
    assert_equal [ 300 ], pricing.prices
  end

  test "membership renewal form with multiple delivery cycles (absences included)" do
    delivery_cycles(:mondays).update!(absences_included_annually: 2)

    pricing = pricing(
      basket_size_id: small_id,
      delivery_cycle_id: thursdays_id)
    assert_equal [ 100 ], pricing.prices

    pricing = pricing(
      basket_size_id: small_id,
      delivery_cycle_id: mondays_id)
    assert_equal [ 80 ], pricing.prices
  end

  test "membership renewal form with multiple delivery cycles (absences included) and complements" do
    basket_complements(:eggs)
      .update!(current_deliveries: Delivery.current_year.limit(2))
    delivery_cycles(:mondays).update!(absences_included_annually: 2)

    pricing = pricing(
      memberships_basket_complements_attributes: {
        "0" => { basket_complement_id: eggs_id, quantity: 1 }
      })
    assert_equal [ 0, 60 ], pricing.prices

    pricing = pricing(
      delivery_cycle_id: thursdays_id,
      memberships_basket_complements_attributes: {
        "0" => { basket_complement_id: eggs_id, quantity: 1 }
      })
    assert_equal [ 60 ], pricing.prices

    pricing = pricing(
      delivery_cycle_id: mondays_id,
      memberships_basket_complements_attributes: {
        "0" => { basket_complement_id: eggs_id, quantity: 1 }
      })
    assert_equal [ 0 ], pricing.prices
  end

  test "membership renewal form complements pricing" do
    pricing = pricing(
      delivery_cycle_id: thursdays_id,
      memberships_basket_complements_attributes: {
        "0" => { basket_complement_id: bread_id, quantity: 1 }
      })
    assert_equal [ 40 ], pricing.prices

    pricing = pricing(
      delivery_cycle_id: thursdays_id,
      memberships_basket_complements_attributes: {
        "0" => { basket_complement_id: eggs_id, quantity: 1 }
      })
    assert_equal [ 60 ], pricing.prices

    pricing = pricing(
      delivery_cycle_id: thursdays_id,
      memberships_basket_complements_attributes: {
        "0" => { basket_complement_id: bread_id, quantity: 1 },
        "2" => { basket_complement_id: eggs_id, quantity: 1 }
      })
    assert_equal [ 100 ], pricing.prices
  end

  test "membership renewal form with activity_participations_demanded_annually" do
    org(
      activity_participations_form_min: 0,
      activity_participations_form_max: 10,
      activity_price: 50)

    basket_sizes(:small).update!(activity_participations_demanded_annually: 2)
    basket_complements(:bread).update!(activity_participations_demanded_annually: 1)

    pricing = pricing(
      delivery_cycle_id: thursdays_id,
      basket_size_id: small_id,
      memberships_basket_complements_attributes: {
        "0" => { basket_complement_id: bread_id, quantity: 1 }
      })
    assert_equal [ 140 ], pricing.prices

    pricing = pricing(
      delivery_cycle_id: thursdays_id,
      basket_size_id: small_id,
      memberships_basket_complements_attributes: {
        "0" => { basket_complement_id: bread_id, quantity: 1 }
      },
      activity_participations_demanded_annually: 5)
    assert_equal [ 140 - (5 - 2 - 1) * 50 ], pricing.prices

    pricing = pricing(
      delivery_cycle_id: thursdays_id,
      basket_size_id: small_id,
      memberships_basket_complements_attributes: {
        "0" => { basket_complement_id: bread_id, quantity: 1 }
      },
      activity_participations_demanded_annually: 0)
    assert_equal [ 140 + (2 + 1) * 50 ], pricing.prices
  end

  test "does not raise when activity participations are set but no delivery cycles apply" do
    org(
      activity_participations_form_min: 0,
      activity_participations_form_max: 10,
      activity_price: 50)

    depot = depots(:farm)
    depot.delivery_cycles.clear

    pricing = pricing(
      waiting_basket_size_id: small_id,
      waiting_depot_id: depot.id,
      waiting_delivery_cycle_id: "",
      waiting_basket_price_extra: "1.0",
      waiting_activity_participations_demanded_annually: "10")

    assert_equal [ 0 ], pricing.prices
    assert_not pricing.present?
  end

  test "does not raise when activity participations are set without depot or cycle" do
    org(
      activity_participations_form_min: 0,
      activity_participations_form_max: 10,
      activity_price: 50)
    DeliveryCycle.visible.each { |cycle| cycle.update!(depots: []) }

    pricing = pricing(
      waiting_basket_size_id: small_id,
      waiting_delivery_cycle_id: "",
      waiting_activity_participations_demanded_annually: "10")

    assert_equal [ 0 ], pricing.prices
  end

  test "basket size with availability restrictions reduces deliveries count" do
    # Small basket is 10 price, mondays has 10 deliveries = 100
    pricing = pricing(
      basket_size_id: small_id,
      delivery_cycle_id: mondays_id)
    assert_equal [ 100 ], pricing.prices

    # Restrict basket size to only part of the year
    # Monday deliveries are from week 14 onwards (April 1 = week 14)
    # Setting first_cweek to 20 should exclude some deliveries
    basket_sizes(:small).update!(first_cweek: 20)

    pricing = pricing(
      basket_size_id: small_id,
      delivery_cycle_id: mondays_id)

    # Should be less than 100 since some deliveries are excluded
    assert pricing.prices.first < 100
  end

  test "basket size with availability restrictions affects depot and cycle pricing too" do
    depots(:bakery).update!(price: 4)

    # Without restrictions: 10 deliveries * (10 basket + 4 depot) = 140
    pricing = pricing(
      basket_size_id: small_id,
      depot_id: bakery_id,
      delivery_cycle_id: mondays_id)
    assert_equal [ 140 ], pricing.prices

    # With restrictions, both basket and depot should use reduced delivery count
    basket_sizes(:small).update!(first_cweek: 20)

    pricing = pricing(
      basket_size_id: small_id,
      depot_id: bakery_id,
      delivery_cycle_id: mondays_id)

    # Should be less than 140
    assert pricing.prices.first < 140
  end

  test "a promotion is subtracted after a price reduction and cannot go below zero" do
    org(features: Current.org.features | [ "price_reductions" ])
    reduction = PriceReduction.create!(
      names: { "en" => "Culture" },
      percentage: 10,
      visible: true)
    code = Promotion.create!(name: "Gift", amount: 20)
    quoted = pricing({
      basket_size_id: small_id,
      delivery_cycle_id: mondays_id,
      price_reduction_id: reduction.id
    }, code)

    assert_equal [ 70 ], quoted.prices
    assert quoted.present?

    code.update!(amount: 500)
    wiped = pricing({
      basket_size_id: small_id,
      delivery_cycle_id: mondays_id,
      price_reduction_id: reduction.id
    }, code)

    assert_equal [ 0 ], wiped.prices
    assert wiped.present?
  end

  test "a card posted as an array of hashes is subtracted" do
    org(features: Current.org.features | [ "price_reductions" ])
    card = price_reduction_card
    reduction = PriceReduction.create!(
      names: { "en" => "Culture" },
      percentage: 10,
      price_reduction_card: card,
      visible: true)
    full = pricing(
      basket_size_id: small_id,
      delivery_cycle_id: mondays_id).prices

    quoted = pricing(
      basket_size_id: small_id,
      delivery_cycle_id: mondays_id,
      price_reduction_id: reduction.id,
      member_cards_attributes: [ {
        "price_reduction_card_id" => card.id.to_s,
        "name" => "Ada",
        "number" => "CC-1",
        "expires_on" => "2024-12-31"
      } ]).prices

    assert_equal full.map { |price| price * 0.9 }, quoted
  end

  test "selecting a reduction is subtracted before its card is complete" do
    org(features: Current.org.features | [ "price_reductions" ])
    card = price_reduction_card
    reduction = PriceReduction.create!(
      names: { "en" => "Culture" },
      percentage: 10,
      price_reduction_card: card,
      visible: true)
    full = pricing(
      basket_size_id: small_id,
      delivery_cycle_id: mondays_id).prices

    quoted = pricing(
      basket_size_id: small_id,
      delivery_cycle_id: mondays_id,
      price_reduction_id: reduction.id).prices

    assert_equal full.map { |price| price * 0.9 }, quoted
  end

  test "a card expired before the default start date is not subtracted" do
    travel_to "2024-12-30"
    Current.reset
    org(features: Current.org.features | [ "price_reductions" ])
    card = price_reduction_card
    reduction = PriceReduction.create!(
      names: { "en" => "Culture" },
      percentage: 10,
      price_reduction_card: card,
      visible: true)
    full = pricing(
      basket_size_id: small_id,
      delivery_cycle_id: mondays_id).prices
    start = Membership.default_started_on(DeliveryCycle.find(mondays_id).next_delivery)

    expired_quote = pricing(
      basket_size_id: small_id,
      delivery_cycle_id: mondays_id,
      price_reduction_id: reduction.id,
      member_cards_attributes: [ {
        "price_reduction_card_id" => card.id.to_s,
        "expires_on" => (start - 1.day).to_s
      } ]).prices

    valid_quote = pricing(
      basket_size_id: small_id,
      delivery_cycle_id: mondays_id,
      price_reduction_id: reduction.id,
      member_cards_attributes: [ {
        "price_reduction_card_id" => card.id.to_s,
        "expires_on" => start.to_s
      } ]).prices

    assert_equal Date.new(2025, 1, 1), start
    assert_equal full, expired_quote
    assert_equal full.map { |price| price * 0.9 }, valid_quote
  end

  test "a fiscal year cap uses the next delivery year, not the last scheduled delivery" do
    org(features: Current.org.features | [ "price_reductions" ])
    Delivery.insert({
      date: Date.new(2025, 6, 2),
      created_at: Time.current,
      updated_at: Time.current
    })
    reduction = PriceReduction.create!(
      names: { "en" => "Yearly" },
      percentage: 10,
      cap_amount: 10,
      cap_mode: "fiscal_year",
      visible: true)
    MembershipPriceReduction.create!(
      membership: memberships(:jane),
      price_reduction: reduction,
      percentage: 10,
      amount: 10)

    quoted = pricing(
      basket_size_id: small_id,
      delivery_cycle_id: mondays_id,
      price_reduction_id: reduction.id)

    assert_equal [ 100 ], quoted.prices
    assert_equal 2024, quoted.send(:quoted_fiscal_year).year
  end

  test "renewal quotes the following fiscal year" do
    org(features: Current.org.features | [ "price_reductions" ])
    reduction = PriceReduction.create!(
      names: { "en" => "Yearly" },
      percentage: 10,
      cap_amount: 10,
      cap_mode: "fiscal_year",
      visible: true)
    MembershipPriceReduction.create!(
      membership: memberships(:jane),
      price_reduction: reduction,
      percentage: 10,
      amount: 10)

    quoted = pricing(
      basket_size_id: small_id,
      delivery_cycle_id: mondays_id,
      selected_price_reduction_id: reduction.id,
      renewal_fiscal_year: 2025)

    assert_equal [ 90 ], quoted.prices
  end

  test "member creation form with waiting_basket_quantity multiplies basket, extra, depot, cycle, and activity prices but not complements" do
    org(
      member_form_basket_quantity: true,
      activity_participations_form_min: 0,
      activity_participations_form_max: 20,
      activity_price: 50)
    basket_sizes(:small).update!(activity_participations_demanded_annually: 2)
    delivery_cycles(:thursdays).update!(price: 5)

    # 10 deliveries: small(10) + extra(2) + bakery(4) + cycle(5) = 21/delivery -> * 3 = 630
    # complement bread(4 * 10 = 40) is NOT multiplied by basket quantity
    # default activities = 3 * 2 = 6; demanded 4 -> -(4 - 6) * 50 = +100
    quoted = pricing(
      waiting_basket_size_id: small_id,
      waiting_basket_quantity: 3,
      waiting_basket_price_extra: "2",
      waiting_depot_id: bakery_id,
      waiting_delivery_cycle_id: thursdays_id,
      waiting_activity_participations_demanded_annually: 4,
      members_basket_complements_attributes: {
        "0" => { basket_complement_id: bread_id, quantity: 1 }
      })

    assert_equal [ 630 + 40 + 100 ], quoted.prices
    assert quoted.present?
  end

  test "member creation form pricing is present when member_form_basket_quantity is enabled even with simple pricing" do
    org(
      member_form_basket_quantity: true,
      features: Current.org.features - [ :basket_price_extra ])
    Depot.update_all(price: 0)
    BasketComplement.update_all(price: 0)
    DeliveryCycle.update_all(price: 0)
    depots(:farm).update!(delivery_cycles: [ delivery_cycles(:mondays) ])
    depots(:bakery).update!(visible: false)
    depots(:home).update!(visible: false)

    quoted = pricing(
      waiting_basket_size_id: small_id,
      waiting_basket_quantity: 1,
      waiting_depot_id: farm_id,
      waiting_delivery_cycle_id: mondays_id)

    assert quoted.present?
    assert_equal [ 100 ], quoted.prices

    org(member_form_basket_quantity: false)
    simple = pricing(
      waiting_basket_size_id: small_id,
      waiting_depot_id: farm_id,
      waiting_delivery_cycle_id: mondays_id)
    assert_not simple.present?
  end

  test "membership renewal pricing with basket_quantity 0 charges only complements" do
    quoted = pricing(
      basket_size_id: small_id,
      basket_quantity: 0,
      depot_id: bakery_id,
      delivery_cycle_id: thursdays_id,
      memberships_basket_complements_attributes: {
        "0" => { basket_complement_id: bread_id, quantity: 2 }
      })

    assert_equal [ 80 ], quoted.prices
    assert quoted.present?
  end

  def stub_cycle_deliveries_count(cycle, count)
    cycle.update_column(:deliveries_counts, { "2024" => count, "2025" => 0 })
    cycle.reload
  end

  def price_reduction_card
    PriceReductionCard.create!(
      names: { "en" => "Culture card" },
      require_name: true,
      require_number: true,
      require_expires_on: true)
  end
end
