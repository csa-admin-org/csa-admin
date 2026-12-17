# frozen_string_literal: true

require "test_helper"

class ShopOrdersControllerTest < ActionDispatch::IntegrationTest
  setup do
    travel_to "2024-01-01"
    host! "admin.acme.test"
    login admins(:super)
  end

  test "edit blanks item price that matches the variant default" do
    order = shop_orders(:john)

    get edit_shop_order_path(order)

    assert_response :success
    price = css_select("input[name='shop_order[items_attributes][0][item_price]']").first
    assert price
    assert_equal "", price["value"].to_s
    assert_equal "5", price["placeholder"]
  end

  test "show refreshes while the invoice is still processing" do
    order = shop_orders(:john)
    order.update_columns(state: Shop::Order::INVOICED_STATE)
    invoice = Invoice.create!(
      member: order.member,
      date: Date.current,
      entity: order,
      items_attributes: { "0" => { description: "Shop", amount: order.amount } })

    get shop_order_path(order)

    assert invoice.processing?
    assert_response :success
    assert_select "[data-controller='auto-refresh']"
  end

  test "edit keeps an item price override" do
    item = shop_order_items(:john_bread_500)
    item.update_column(:item_price, 6.5)

    get edit_shop_order_path(item.order)

    assert_response :success
    price = css_select("input[name='shop_order[items_attributes][0][item_price]']").first
    assert_equal "6.5", price["value"]
    assert_equal "5", price["placeholder"]
  end

  test "new form copies the order onto the next delivery when it is already on the current one" do
    order = shop_orders(:john)
    item = shop_order_items(:john_bread_500)
    order.update!(amount_percentage: 12.5)
    item.update_column(:item_price, 7.5)
    current = Delivery.shop_open.next
    nxt = Delivery.shop_open.coming.where("date > ?", current.date).first

    assert_equal current, order.delivery

    get new_shop_order_path(shop_order_id: order.id)

    assert_response :success
    assert_select "select[name='shop_order[member_id]'] option[selected][value='#{order.member_id}']"
    assert_select "select[name='shop_order[delivery_gid]'] option[selected][value='#{nxt.gid}']"
    assert_select "input[name='shop_order[amount_percentage]'][value='12.5']"
    variant = "select[name='shop_order[items_attributes][0][product_variant_id]']"
    assert_select "#{variant} option[selected][value='#{item.product_variant_id}']"
    assert_select "input[name='shop_order[items_attributes][0][quantity]'][value='#{shop_quantity(item.quantity)}']"
    assert_select "input[name='shop_order[items_attributes][0][item_price]'][value='7.5']"
  end

  test "new form copies the order onto the current delivery when it is a different one" do
    current = Delivery.shop_open.next
    source = create_shop_order(member: members(:jane), delivery: deliveries(:thursday_1))

    assert_not_equal current, source.delivery

    get new_shop_order_path(shop_order_id: source.id)

    assert_response :success
    assert_select "select[name='shop_order[member_id]'] option[selected][value='#{source.member_id}']"
    assert_select "select[name='shop_order[delivery_gid]'] option[selected][value='#{current.gid}']"
  end

  test "new form skips discarded products and variants" do
    kept = shop_product_variants(:oil_500)
    discarded_variant = shop_product_variants(:bread_500)
    discarded_product = shop_products(:flour)
    source = create_shop_order(
      member: members(:jane),
      delivery: deliveries(:thursday_1),
      items_attributes: {
        "0" => {
          product_id: kept.product_id,
          product_variant_id: kept.id,
          quantity: 1
        },
        "1" => {
          product_id: discarded_variant.product_id,
          product_variant_id: discarded_variant.id,
          quantity: 2
        },
        "2" => {
          product_id: discarded_product.id,
          product_variant_id: shop_product_variants(:flour_wheat).id,
          quantity: 3
        }
      }
    )
    discarded_variant.discard
    discarded_product.discard

    get new_shop_order_path(shop_order_id: source.id)

    assert_response :success
    assert_select "option[selected][value='#{kept.id}']"
    assert_select "option[selected][value='#{discarded_variant.id}']", count: 0
    assert_select "option[selected][value='#{shop_product_variants(:flour_wheat).id}']", count: 0
  end

  test "index total sidebar succeeds when sorted by depot" do
    delivery = deliveries(:monday_1)
    shop_orders(:john).update_column(:depot_id, depots(:farm).id)

    get shop_orders_path, params: {
      q: { _delivery_gid_eq: delivery.gid },
      order: "depots.name_desc"
    }

    assert_response :success
  end

  test "index enables delivery PDF only when filtered by delivery" do
    travel_to "2024-01-01"
    login admins(:super)

    get shop_orders_path

    assert_response :success
    assert_select ".paginated-collection-footer a.export-link", text: "CSV"
    assert_select ".paginated-collection-footer a.export-link", text: "XLSX"
    assert_select "a.action-item-button", text: "XLSX", count: 0
    assert_select "a[href*='#{delivery_shop_orders_path(format: :pdf)}']", false

    delivery = deliveries(:monday_1)

    get shop_orders_path, params: { q: { _delivery_gid_eq: delivery.gid } }

    assert_response :success
    plain = ActionController::Base.helpers.strip_tags(delivery.display_name)
    title = css_select("title").text
    assert_includes title, plain
    assert_not_includes title, "<"
    assert_select "a.action-item-button[href*='.pdf']",
      text: I18n.t("active_admin.shared.action_items.delivery_orders")
  end

  test "pending period order shows period invoice action and hides single invoice action" do
    travel_to "2024-04-10"
    members(:jane).update!(shop_invoice_period: "month")
    order = create_shop_order(member: members(:jane), delivery: deliveries(:monday_1))
    sibling = create_shop_order(member: members(:jane), delivery: deliveries(:thursday_1))

    get shop_order_path(order)

    assert_response :success
    assert_select ".admin-info-pane", text: /##{sibling.id}/
    assert_select "form[action='#{invoice_period_shop_order_path(order)}']"
    assert_select "form[action='#{invoice_shop_order_path(order)}']", count: 0
    assert_select "a[href='#{invoice_shop_order_path(order)}']", count: 0
  end

  test "invoice now bills every pending order in the period" do
    travel_to "2024-04-10"
    members(:jane).update!(shop_invoice_period: "month")
    order = create_shop_order(member: members(:jane), delivery: deliveries(:monday_1))
    sibling = create_shop_order(member: members(:jane), delivery: deliveries(:thursday_1))

    assert_difference -> { Invoice.count }, 1 do
      post invoice_period_shop_order_path(order)
    end

    assert_redirected_to invoice_path(order.reload.invoice)
    assert_equal order.invoice, sibling.reload.invoice
    assert_equal "Shop::OrderGroup", order.invoice.entity_type
  end

  test "delivery PDF is allowed for superadmin" do
    delivery = deliveries(:monday_1)

    get delivery_shop_orders_path(delivery_gid: delivery.gid, format: :pdf)

    assert_response :success
    assert_equal "application/pdf", response.media_type
  end

  test "delivery PDF is allowed for shop writer" do
    admins(:external).permission.update!(rights: { shop: :write })
    login admins(:external)
    delivery = deliveries(:monday_1)

    get delivery_shop_orders_path(delivery_gid: delivery.gid, format: :pdf)

    assert_response :success
    assert_equal "application/pdf", response.media_type
  end

  test "delivery PDF is allowed for read-only admin" do
    login admins(:external)
    delivery = deliveries(:monday_1)

    get delivery_shop_orders_path(delivery_gid: delivery.gid, format: :pdf)

    assert_response :success
    assert_equal "application/pdf", response.media_type
  end

  test "delivery PDF is forbidden when shop feature is disabled" do
    org(features: [])
    delivery = deliveries(:monday_1)

    get delivery_shop_orders_path(delivery_gid: delivery.gid, format: :pdf)

    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]
  end

  test "create re-renders form with validation errors when item has no product variant" do
    assert_no_difference -> { Shop::Order.count } do
      post shop_orders_path, params: {
        shop_order: {
          member_id: members(:jane).id,
          delivery_gid: deliveries(:thursday_1).gid,
          items_attributes: {
            "0" => {
              product_variant_id: "",
              quantity: "1",
              item_price: ""
            }
          }
        }
      }
    end

    assert_response :unprocessable_entity
    assert_select "li#shop_order_items_attributes_0_product_variant_input p.inline-errors", text: /must exist/
  end
end
