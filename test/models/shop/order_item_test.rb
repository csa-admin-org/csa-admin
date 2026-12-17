# frozen_string_literal: true

require "test_helper"

class Shop::OrderItemTest < ActiveSupport::TestCase
  test "product variant assignment sets the product without a product id" do
    order = create_shop_order(items_attributes: {
      "0" => {
        product_variant_id: shop_product_variants(:oil_500).id,
        quantity: 1
      }
    })

    assert_equal shop_products(:oil), order.items.sole.product
    assert_equal 6, order.items.sole.item_price
  end

  test "blank product variant assignment does not raise" do
    item = Shop::OrderItem.new
    item.product_variant_id = ""

    assert_nil item.product_variant
    assert_nil item.product
    assert_nil item.item_price
  end

  test "set product variant price by default" do
    order = create_shop_order(items_attributes: {
      "0" => {
        product_id: shop_products(:bread).id,
        product_variant_id: shop_product_variants(:bread_500).id,
        item_price: "",
        quantity: 2
      },
      "1" => {
        product_id: shop_products(:oil).id,
        product_variant_id: shop_product_variants(:oil_500).id,
        item_price: "5.5",
        quantity: 3
      }
    })

    assert_equal 2 * 5 + 3 * 5.5, order.amount
    first_item = order.items.first
    assert_equal 5, first_item.item_price
    assert_equal 2, first_item.quantity
    assert_equal 2 * 5, first_item.amount
    last_item = order.items.last
    assert_equal 5.5, last_item.item_price
    assert_equal 3, last_item.quantity
    assert_equal 3 * 5.5, last_item.amount
  end

  test "validate available stock on creation (pending)" do
    shop_product_variants(:bread_500).update!(stock: 2)

    order = build_shop_order(items_attributes: {
      "0" => {
        product_id: shop_products(:bread).id,
        product_variant_id: shop_product_variants(:bread_500).id,
        quantity: 3
      }
    })

    order.validate
    assert_includes order.items.first.errors[:quantity], "must be less than or equal to 2"
  end

  test "validate and update stock on update (pending)" do
    product = shop_products(:bread)
    shop_product_variants(:bread_500).update!(stock: 2)

    order = create_shop_order(items_attributes: {
      "0" => {
        product_id: shop_products(:bread).id,
        product_variant_id: shop_product_variants(:bread_500).id,
        quantity: 1
      }
    })

    assert_equal 1, product.variants.first.reload.stock

    order.update(items_attributes: {
      "0" => {
        id: order.items.first.id,
        product_id: shop_products(:bread).id,
        product_variant_id: shop_product_variants(:bread_500).id,
        quantity: 3
      }
    })

    assert_includes order.items.first.errors[:quantity], "must be less than or equal to 2"

    order.update!(items_attributes: {
      "0" => {
        id: order.items.first.id,
        product_id: shop_products(:bread).id,
        product_variant_id: shop_product_variants(:bread_500).id,
        quantity: 2
      }
    })

    assert_equal 0, product.variants.first.reload.stock
  end

  test "kilogram line prices weight and describes the sold quantity" do
    variant = shop_product_variants(:flour_wheat)
    variant.update!(unit: "kg", price: 3, weight_in_kg: 1)

    order = create_shop_order(items_attributes: {
      "0" => {
        product_id: shop_products(:flour).id,
        product_variant_id: variant.id,
        quantity: "1.25"
      }
    })
    item = order.items.sole

    assert_equal "3.75".to_d, item.amount
    assert_equal "1.25".to_d, item.weight_in_kg
    assert_equal(
      "#{I18n.t("units.kg_quantity", quantity: "1.25")} x 3.00/#{I18n.t("units.kg.flex")}",
      item.priced_quantity)

    item.quantity = "1.001"
    assert_not item.valid?
    assert item.errors[:quantity].any?
  end

  test "piece line refuses a partial piece and keeps its description and weight" do
    variant = shop_product_variants(:oil_500)
    order = create_shop_order(items_attributes: {
      "0" => {
        product_id: shop_products(:oil).id,
        product_variant_id: variant.id,
        quantity: 2
      }
    })
    item = order.items.sole

    assert_equal 1, item.weight_in_kg
    assert_match(/\A2x /, item.priced_quantity)
    assert_not_includes item.description, "kg"

    item.quantity = "1.5"
    assert_not item.valid?
    assert item.errors[:quantity].any?
  end

  test "pending kilogram quantity edit decrements stock by the decimal difference" do
    variant = shop_product_variants(:flour_wheat)
    variant.update!(unit: "kg", stock: 10)

    order = create_shop_order(items_attributes: {
      "0" => {
        product_id: shop_products(:flour).id,
        product_variant_id: variant.id,
        quantity: "1.25"
      }
    })

    order.update!(items_attributes: {
      "0" => {
        id: order.items.sole.id,
        quantity: 2
      }
    })

    assert_equal "8.0".to_d, variant.reload.stock
  end

  test "validate product is available for delivery" do
    travel_to "2024-01-01"
    delivery = deliveries(:thursday_1)
    delivery.update!(basket_complements: [])
    product = shop_products(:oil)
    variant = shop_product_variants(:oil_500)
    variant.update!(basket_complement: basket_complements(:eggs))

    assert_includes delivery.available_shop_products(depots(:farm)), product

    order = build_shop_order(
      delivery: delivery,
      items_attributes: {
        "0" => {
          product_id: product.id,
          product_variant_id: variant.id,
          quantity: 1
        }
      })

    order.validate
    assert_includes order.items.first.errors[:product], "Not available for this delivery"
  end

  test "validate selected variant is available" do
    product = shop_products(:oil)
    variant = shop_product_variants(:oil_500)
    variant.update!(available: false)

    order = build_shop_order(items_attributes: {
      "0" => {
        product_id: product.id,
        product_variant_id: variant.id,
        quantity: 1
      }
    })

    order.validate
    assert_includes order.items.first.errors[:product], "Not available for this delivery"
  end

  test "releases stock when deleting order (pending)" do
    product = shop_products(:bread)
    shop_product_variants(:bread_500).update!(stock: 3)

    order = create_shop_order(items_attributes: {
      "0" => {
        product_id: shop_products(:bread).id,
        product_variant_id: shop_product_variants(:bread_500).id,
        quantity: 2
      }
    })

    assert_equal 1, product.variants.first.reload.stock
    assert_difference -> { product.variants.first.reload.stock }, 2 do
      order.destroy!
    end
  end

  test "amount and validations handle nil item_price, quantity, or product_variant" do
    org(shop_order_maximum_weight_in_kg: 10)
    item = Shop::OrderItem.new(item_price: 5, quantity: nil)
    assert_equal 0, item.amount
    assert_equal 0, item.amount_after_percentage
    assert_equal 0, item.weight_in_kg

    %w[cart pending].each do |state|
      order = build_shop_order(
        state: state,
        depot: depots(:farm),
        amount_percentage: 10,
        items_attributes: {
          "0" => {
            product_id: shop_products(:oil).id,
            product_variant_id: "",
            quantity: "0.5",
            item_price: ""
          }
        })

      assert_not order.valid?
      assert_equal 0, order.amount
      assert order.items.sole.errors[:product_variant].any?
      assert order.items.sole.errors[:item_price].any?
    end
  end
end
