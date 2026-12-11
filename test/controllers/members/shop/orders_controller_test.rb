# frozen_string_literal: true

require "test_helper"
require "open3"

class Members::Shop::OrdersControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "members.acme.test"
    travel_to "2024-04-01"
    login(members(:jane))
  end

  test "plus payload on a kilogram line adds one kilogram" do
    variant = shop_product_variants(:flour_wheat)
    variant.update!(unit: "kg", stock: 10)
    order = cart_with(variant, "0.66")

    patch members_shop_order_path(order), params: item_params(order, "1.66")

    assert_equal "1.66".to_d, order.reload.items.sole.quantity
  end

  test "minus payload of zero removes a half kilogram line" do
    variant = shop_product_variants(:flour_wheat)
    variant.update!(unit: "kg")
    order = cart_with(variant, "0.5")

    patch members_shop_order_path(order), params: item_params(order, "0")

    assert_empty order.reload.items
  end

  test "kilogram buttons snap a fractional quantity" do
    output, status = Open3.capture2e(
      { "NODE_OPTIONS" => "--disable-warning=MODULE_TYPELESS_PACKAGE_JSON" },
      "node", "--test",
      Rails.root.join("test/javascript/quantity_step.test.mjs").to_s)
    assert_equal 0, status.exitstatus, output
  end

  test "plus stays available when less than a kilogram remains" do
    variant = shop_product_variants(:flour_wheat)
    variant.update!(unit: "kg", stock: "11.02")
    order = cart_with(variant, "11")

    get members_shop_order_path(order)

    assert_response :success
    assert_select "button.shop-qty-btn.is-plus:not([disabled])"

    patch members_shop_order_path(order), params: item_params(order, "11.02")

    assert_equal "11.02".to_d, order.reload.items.sole.quantity
  end

  test "piece plus payload adds one and a half piece is rejected" do
    order = create_shop_order(state: "cart")

    patch members_shop_order_path(order), params: item_params(order, "2")
    assert_equal 2, order.reload.items.sole.quantity.to_d

    patch members_shop_order_path(order), params: item_params(order, "1.5")
    assert_response :unprocessable_entity
    assert_includes response.body, "must be an integer"
    assert_equal 2, order.reload.items.sole.quantity.to_d
  end

  test "cannot view, update, confirm, unconfirm, or destroy another member's order" do
    other_cart = create_shop_order(
      member: members(:john),
      delivery: deliveries(:thursday_1),
      depot: depots(:bakery),
      state: "cart")
    other_pending = create_shop_order(
      member: members(:bob),
      delivery: deliveries(:thursday_1),
      depot: depots(:bakery),
      state: "pending")

    get members_shop_order_path(other_cart)
    assert_response :not_found

    patch members_shop_order_path(other_cart), params: item_params(other_cart, "5")
    assert_response :not_found
    assert_equal 1, other_cart.reload.items.sole.quantity

    post confirm_members_shop_order_path(other_cart)
    assert_response :not_found
    assert other_cart.reload.cart?

    post unconfirm_members_shop_order_path(other_pending)
    assert_response :not_found
    assert other_pending.reload.pending?

    delete members_shop_order_path(other_cart)
    assert_response :not_found
    assert Shop::Order.exists?(other_cart.id)

    delete members_shop_order_path(other_pending)
    assert_response :not_found
    assert Shop::Order.exists?(other_pending.id)
  end

  test "confirm transitions cart order to pending and decrements stock" do
    variant = shop_product_variants(:oil_500)
    initial_stock = variant.stock
    order = create_shop_order(state: "cart")

    post confirm_members_shop_order_path(order)

    assert_redirected_to members_shop_order_path(order)
    assert order.reload.pending?
    assert_equal initial_stock - 1, variant.reload.stock
  end

  test "confirm returns unprocessable_entity when already pending or invoiced" do
    pending_order = create_shop_order(state: "pending")
    post confirm_members_shop_order_path(pending_order)
    assert_response :unprocessable_entity
    assert pending_order.reload.pending?

    stub_invoice_pdf
    invoiced_order = create_shop_order(
      state: "pending",
      delivery: shop_special_deliveries(:wednesday))
    perform_enqueued_jobs { invoiced_order.invoice! }
    post confirm_members_shop_order_path(invoiced_order)
    assert_response :unprocessable_entity
    assert invoiced_order.reload.invoiced?
  end

  test "confirm redirects past shop closing deadline" do
    org(
      shop_delivery_open_delay_in_days: 2,
      shop_delivery_open_last_day_end_time: Tod::TimeOfDay.parse("12:00:00"))
    order = create_shop_order(state: "cart")
    travel_to "2024-04-02 12:00:01"

    post confirm_members_shop_order_path(order)

    assert_redirected_to members_shop_path
    assert order.reload.cart?
  end

  test "unconfirm transitions pending order back to cart and restores stock" do
    variant = shop_product_variants(:oil_500)
    order = create_shop_order(state: "cart")
    order.confirm!
    stock_after_confirm = variant.reload.stock

    post unconfirm_members_shop_order_path(order)

    assert_redirected_to members_shop_order_path(order)
    assert order.reload.cart?
    assert_equal stock_after_confirm + 1, variant.reload.stock
  end

  test "unconfirm is rejected when cart, invoiced, or past deadline" do
    cart_order = create_shop_order(state: "cart")
    post unconfirm_members_shop_order_path(cart_order)
    assert_response :unprocessable_entity
    assert cart_order.reload.cart?

    stub_invoice_pdf
    invoiced_order = create_shop_order(
      state: "pending",
      delivery: shop_special_deliveries(:wednesday))
    perform_enqueued_jobs { invoiced_order.invoice! }
    post unconfirm_members_shop_order_path(invoiced_order)
    assert_response :unprocessable_entity
    assert invoiced_order.reload.invoiced?

    pending_order = cart_order
    pending_order.confirm!
    variant = shop_product_variants(:oil_500)
    stock_before = variant.reload.stock
    org(
      shop_delivery_open_delay_in_days: 2,
      shop_delivery_open_last_day_end_time: Tod::TimeOfDay.parse("12:00:00"))
    travel_to "2024-04-02 12:00:01"

    post unconfirm_members_shop_order_path(pending_order)

    assert_response :unprocessable_entity
    assert pending_order.reload.pending?
    assert_equal stock_before, variant.reload.stock
  end

  test "destroy deletes cart or pending order before deadline and restores stock" do
    cart_order = create_shop_order(state: "cart")
    delete members_shop_order_path(cart_order)
    assert_redirected_to members_shop_path
    assert_not Shop::Order.exists?(cart_order.id)

    variant = shop_product_variants(:oil_500)
    pending_order = create_shop_order(state: "cart")
    pending_order.confirm!
    stock_after_confirm = variant.reload.stock

    delete members_shop_order_path(pending_order)

    assert_redirected_to members_shop_path
    assert_not Shop::Order.exists?(pending_order.id)
    assert_equal stock_after_confirm + 1, variant.reload.stock
  end

  test "destroy is rejected past deadline or when invoiced" do
    stub_invoice_pdf
    invoiced_order = create_shop_order(state: "pending")
    perform_enqueued_jobs { invoiced_order.invoice! }

    delete members_shop_order_path(invoiced_order)
    assert_response :unprocessable_entity
    assert Shop::Order.exists?(invoiced_order.id)

    invoiced_order.cancel!
    org(
      shop_delivery_open_delay_in_days: 2,
      shop_delivery_open_last_day_end_time: Tod::TimeOfDay.parse("12:00:00"))
    travel_to "2024-04-02 12:00:01"

    delete members_shop_order_path(invoiced_order)
    assert_response :unprocessable_entity
    assert Shop::Order.exists?(invoiced_order.id)
  end

  test "update is rejected past deadline or when invoiced" do
    stub_invoice_pdf
    invoiced_order = create_shop_order(state: "pending")
    perform_enqueued_jobs { invoiced_order.invoice! }

    patch members_shop_order_path(invoiced_order), params: item_params(invoiced_order, "3")
    assert_response :unprocessable_entity
    assert_equal 1, invoiced_order.reload.items.sole.quantity

    invoiced_order.cancel!
    org(
      shop_delivery_open_delay_in_days: 2,
      shop_delivery_open_last_day_end_time: Tod::TimeOfDay.parse("12:00:00"))
    travel_to "2024-04-02 12:00:01"

    patch members_shop_order_path(invoiced_order), params: item_params(invoiced_order, "3")
    assert_response :unprocessable_entity
    assert_equal 1, invoiced_order.reload.items.sole.quantity
  end

  test "amount_percentage tampering outside org config is stripped" do
    org(shop_member_percentages: [ 5, 10 ])
    order = create_shop_order(state: "cart")

    patch members_shop_order_path(order), params: {
      shop_order: {
        amount_percentage: "10",
        items_attributes: { "0" => { id: order.items.sole.id, quantity: "1" } }
      }
    }
    assert_equal 10, order.reload.amount_percentage

    patch members_shop_order_path(order), params: {
      shop_order: {
        amount_percentage: "-50",
        items_attributes: { "0" => { id: order.items.sole.id, quantity: "1" } }
      }
    }
    assert_nil order.reload.amount_percentage

    patch members_shop_order_path(order), params: {
      shop_order: { amount_percentage: "10.5" }
    }
    assert_redirected_to members_shop_order_path(order)
    assert_nil order.reload.amount_percentage

    org(shop_member_percentages: [])
    patch members_shop_order_path(order), params: {
      shop_order: { amount_percentage: "10" }
    }
    assert_nil order.reload.amount_percentage
  end

  test "update morphs the order so keyboard focus can stay on the quantity" do
    order = create_shop_order(state: "cart")

    patch members_shop_order_path(order),
      params: item_params(order, "2"),
      headers: { "Accept" => "text/vnd.turbo-stream.html" }

    assert_response :success
    assert_includes response.body, 'action="update"'
    assert_includes response.body, 'method="morph"'
    assert_includes response.body, 'target="order"'
    assert_equal 2, order.reload.items.sole.quantity.to_d
  end

  test "update rejects quantity exceeding variant stock" do
    shop_product_variants(:oil_500).update!(stock: 3)
    order = cart_with(shop_product_variants(:oil_500), 2)

    patch members_shop_order_path(order), params: item_params(order, "4")
    assert_response :unprocessable_entity
    assert_includes response.body, "must be less than or equal to 3"
    assert_equal 2, order.reload.items.sole.quantity.to_d

    patch members_shop_order_path(order), params: item_params(order, "3")
    assert_redirected_to members_shop_order_path(order)
    assert_equal 3, order.reload.items.sole.quantity.to_d
  end

  private

  def cart_with(variant, quantity)
    create_shop_order(state: "cart", items_attributes: {
      "0" => {
        product_id: variant.product_id,
        product_variant_id: variant.id,
        quantity: quantity
      }
    })
  end

  def item_params(order, quantity)
    {
      shop_order: {
        items_attributes: {
          "0" => { id: order.items.sole.id, quantity: quantity }
        }
      }
    }
  end
end
