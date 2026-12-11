# frozen_string_literal: true

require "application_system_test_case"

class Members::ShopOrdersTest < ApplicationSystemTestCase
  setup do
    sign_in(members(:jane))
  end

  test "order base errors are announced and quantity buttons sit outside the label" do
    travel_to "2024-04-01"
    org(shop_order_minimal_amount: 100)
    order = create_shop_order(state: "cart")

    visit "/shop/orders/#{order.id}"

    assert_selector ".shop-errors[role=alert]"
    assert_selector "label[for='shop_order_items_attributes_0_quantity']"
    assert_no_selector "label[for='shop_order_items_attributes_0_quantity'] button"
    assert_selector ".shop-qty-btn", count: 2
  end

  test "pending period order names the billing date, not an email about to arrive" do
    travel_to "2024-04-01"
    members(:jane).update!(shop_invoice_period: "month")
    order = create_shop_order(state: "pending")

    visit "/shop/orders/#{order.id}"

    assert_text "It will be invoiced with your other orders of the period on Wednesday 1 May 2024"
    assert_no_text "An invoice will be sent to you shortly"
  end

  test "unavailable product in cart order" do
    travel_to "2024-04-01"
    order = create_shop_order(state: "cart")
    shop_products(:oil).update!(available: false)

    visit "/shop/orders/#{order.id}"
    assert_equal "/shop/orders/#{order.id}", current_path

    within ".shop-order-item" do
      assert_text "unavailable"
    end
    assert_selector "label[for='shop_order_items_attributes_0_quantity']"
    assert_no_selector "label[for='shop_order_items_attributes_0_quantity'] button"

    button = find("button[data-test-confirm-order]")
    assert button.disabled?
  end

  test "cart can be finalize depending date" do
    travel_to "2024-04-02 12:00:00"
    org(
      shop_delivery_open_delay_in_days: 2,
      shop_delivery_open_last_day_end_time: Tod::TimeOfDay.parse("12:00:00"))
    order = create_shop_order(state: "cart")

    visit "/shop/orders/#{order.id}"
    assert_equal "/shop/orders/#{order.id}", current_path

    assert_text "Your order can be placed or modified until Tuesday 2 April 2024, 12:00."
    assert_button "Order"

    travel_to "2024-04-02 12:00:01"
    visit "/shop/orders/#{order.id}"
    assert_equal "/shop", current_path
    assert_text "It is no longer possible to place an order for this delivery."
  end

  test "add a percentage to the pending order" do
    travel_to "2024-04-01"
    org(shop_member_percentages: [ 5, 10, 20 ])
    order = create_shop_order(state: "cart")

    visit "/shop/orders/#{order.id}"
    assert_equal "/shop/orders/#{order.id}", current_path

    assert_text "Total CHF 6.00"

    select "Support +10%"
    find("input[data-test-update-order]").click

    assert_text "Total CHF 6.60"
  end

  test "pending order can be modified/deleted depending date" do
    travel_to "2024-04-02 12:00:00"
    org(
      shop_delivery_open_delay_in_days: 2,
      shop_delivery_open_last_day_end_time: Tod::TimeOfDay.parse("12:00:00"))
    order = create_shop_order

    visit "/shop/orders/#{order.id}"
    assert_equal "/shop/orders/#{order.id}", current_path
    assert_text "Your order has been received but can still be canceled or modified until Tuesday 2 April 2024, 12:00"
    assert_button "Edit"
    assert_button "Cancel order"

    travel_to "2024-04-02 12:00:01"
    visit "/shop/orders/#{order.id}"
    assert_equal "/shop/orders/#{order.id}", current_path
    assert_text "Your order is being prepared. An invoice will be sent to you shortly by email."
    assert_no_button "Edit"
    assert_no_button "Cancel order"
  end

  test "invoiced order" do
    stub_invoice_pdf
    travel_to "2024-04-01"
    org(
      shop_delivery_open_delay_in_days: 2,
      shop_delivery_open_last_day_end_time: Tod::TimeOfDay.parse("12:00:00"))
    order = create_shop_order
    perform_enqueued_jobs do
      order.invoice!
    end

    visit "/shop/orders/#{order.id}"
    assert_equal "/shop/orders/#{order.id}", current_path

    assert_text "Your order is ready, the invoice has been sent to you by email."
    assert_link "Invoice ##{order.invoice.id}"
    assert_text "Have a question? Feel free to contact us"
  end
end
