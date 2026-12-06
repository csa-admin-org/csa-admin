# frozen_string_literal: true

require "test_helper"

class Members::Shop::OrderItemsControllerTest < ActionDispatch::IntegrationTest
  include ShopHelper

  setup do
    host! "members.acme.test"
    travel_to "2024-04-01"
  end

  def login(member)
    session = Session.create!(
      member: member,
      email: member.emails_array.first,
      remote_addr: "127.0.0.1",
      user_agent: "Test Browser")
    get "/sessions/#{session.generate_token_for(:redeem)}"
  end

  test "create renders turbo_stream with cart partial" do
    order = create_shop_order(member: members(:jane), state: "cart")

    login(members(:jane))

    assert_changes -> { order.reload.items.sum(:quantity) }, from: 1, to: 2 do
      post members_shop_order_order_items_path(order),
        params: { variant_id: shop_product_variants(:oil_500).id },
        headers: { "Accept" => "text/vnd.turbo-stream.html" }
    end

    assert_response :success
    assert_match "cart", response.body
  end

  test "cannot add item to another member's order" do
    other_order = create_shop_order(
      member: members(:john),
      delivery: deliveries(:thursday_1),
      depot: depots(:bakery),
      state: "cart")

    login(members(:jane))

    assert_no_changes -> { other_order.reload.items.sum(:quantity) } do
      post members_shop_order_order_items_path(other_order),
        params: { variant_id: shop_product_variants(:oil_500).id },
        headers: { "Accept" => "text/vnd.turbo-stream.html" }
    end

    assert_response :not_found
  end

  test "create renders turbo_stream with unprocessable_entity on stock error" do
    variant = shop_product_variants(:oil_500)
    variant.update!(stock: 1)
    order = create_shop_order(member: members(:jane), state: "cart")

    login(members(:jane))

    assert_no_changes -> { order.reload.items.sum(:quantity) } do
      post members_shop_order_order_items_path(order),
        params: { variant_id: variant.id },
        headers: { "Accept" => "text/vnd.turbo-stream.html" }
    end

    assert_response :unprocessable_entity
    assert_includes response.media_type, "turbo-stream"
    assert_match "cart", response.body
    assert_match "product_variant_#{variant.id}", response.body
  end

  test "create renders html with unprocessable_entity on stock error" do
    variant = shop_product_variants(:oil_500)
    variant.update!(stock: 1)
    order = create_shop_order(member: members(:jane), state: "cart")

    login(members(:jane))

    assert_no_changes -> { order.reload.items.sum(:quantity) } do
      post members_shop_order_order_items_path(order),
        params: { variant_id: variant.id }
    end

    assert_response :unprocessable_entity
  end

  test "cannot add item to pending, invoiced, or closed order" do
    order = create_shop_order(member: members(:jane), state: "pending")
    login(members(:jane))

    assert_no_changes -> { order.reload.items.sum(:quantity) } do
      post members_shop_order_order_items_path(order),
        params: { variant_id: shop_product_variants(:oil_1000).id },
        headers: { "Accept" => "text/vnd.turbo-stream.html" }
    end
    assert_response :unprocessable_entity

    order.invoice!
    assert_no_changes -> { order.reload.items.sum(:quantity) } do
      post members_shop_order_order_items_path(order),
        params: { variant_id: shop_product_variants(:oil_1000).id }
    end
    assert_redirected_to members_shop_path
  end
end
