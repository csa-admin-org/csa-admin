# frozen_string_literal: true

require "test_helper"

class AdminTableRowNavigationTest < ActionDispatch::IntegrationTest
  setup do
    travel_to "2024-01-01"
    host! "admin.acme.test"
    login admins(:super)
  end

  test "sortable depot rows remain excluded from table row navigation" do
    get depot_path(depots(:home), delivery_id: deliveries(:monday_1).id)

    assert_response :success
    assert_select "tbody[data-controller='sortable']"
    assert_select "tbody[data-controller='sortable'] tr[data-table-row-target='row']", count: 0
  end

  test "special delivery show renders ordered product" do
    delivery = shop_special_deliveries(:wednesday)
    product = shop_products(:bread)
    delivery.products << product
    create_shop_order(
      delivery: delivery,
      items_attributes: {
        "0" => {
          product_id: product.id,
          product_variant_id: shop_product_variants(:bread_500).id,
          quantity: 1
        }
      })

    get shop_special_delivery_path(delivery)

    assert_response :success
    assert_select "a[href=?]", edit_shop_product_path(product)
  end
end
