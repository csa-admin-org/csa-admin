# frozen_string_literal: true

require "test_helper"

class Checker::DeliveryBasketContentAvgPricesTest < ActiveSupport::TestCase
  test "diffs detects swapped prices between basket sizes" do
    checker = Checker::DeliveryBasketContentAvgPrices.new(deliveries(:monday_1))

    diffs = checker.diffs(
      { "1" => "20.0", "2" => "30.0" },
      { "1" => "30.0", "2" => "20.0" })

    assert_equal [ BigDecimal("10.0"), BigDecimal("10.0") ], diffs
  end

  test "diffs detects newly populated or removed basket sizes" do
    checker = Checker::DeliveryBasketContentAvgPrices.new(deliveries(:monday_1))

    assert_equal [ BigDecimal("78.0"), BigDecimal("122.0") ],
      checker.diffs({}, { "1" => "78.0", "2" => "122.0" })
    assert_equal [ BigDecimal("0.0"), BigDecimal("90.0") ],
      checker.diffs({ "1" => "50.0" }, { "1" => "50.0", "2" => "90.0" })
    assert_equal [ BigDecimal("50.0") ],
      checker.diffs({ "1" => "50.0" }, {})
  end

  test "diffs compares by basket size id rather than lexicographical string order" do
    checker = Checker::DeliveryBasketContentAvgPrices.new(deliveries(:monday_1))

    diffs = checker.diffs(
      { "1" => "9.0", "2" => "100.0" },
      { "1" => "10.0", "2" => "100.0" })

    assert_equal [ BigDecimal("1.0"), BigDecimal("0.0") ], diffs
  end

  test "check! notifies and updates when cached avg prices are empty or swapped" do
    travel_to "2024-04-01"
    delivery = deliveries(:monday_1)
    create_basket_content(
      delivery: delivery,
      basket_size_ids_quantities: { small_id => 10, medium_id => 20 },
      unit: "pc",
      unit_price: 2)
    expected = delivery.reload.basket_content_avg_prices
    assert_equal({ small_id.to_s => "20.0", medium_id.to_s => "40.0" }, expected)

    [
      {},
      { small_id.to_s => "40.0", medium_id.to_s => "20.0" }
    ].each do |stale_cache|
      delivery.update_column(:basket_content_avg_prices, stale_cache)

      events = []
      Rails.event.stub(:notify, ->(name, **payload) { events << [ name, payload ] }) do
        Checker::DeliveryBasketContentAvgPrices.new(delivery.reload).check!
      end

      assert_equal 1, events.size, "expected mismatch notification for #{stale_cache.inspect}"
      name, payload = events.sole
      assert_equal :delivery_basket_content_avg_prices_mismatch, name
      assert_equal delivery.id, payload[:delivery_id]
      assert_equal stale_cache, payload[:before]
      assert_equal expected, payload[:after]
      assert_equal expected, delivery.reload.basket_content_avg_prices
    end
  end
end
