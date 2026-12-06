# frozen_string_literal: true

require "test_helper"

class Liquid::BasketContentDropTest < ActiveSupport::TestCase
  test "exposes the producer name without requiring it in the template" do
    travel_to "2024-04-01"
    basket = baskets(:jane_1)
    product = basket_content_products(:carrots)
    product.update!(producer: producers(:farm))
    create_basket_content(
      delivery: basket.delivery,
      product: product,
      basket_size_ids_quantities: { large_id => 1 },
      depots: Depot.all,
      unit: "pc")

    drop = Liquid::BasketContentDrop.new(basket, basket.contents.first)
    template = Liquid::Template.parse("{{ content.product }} {{ content.producer }}")

    assert_equal "Carrots", drop.product
    assert_equal "Farm", drop.producer
    assert_equal "Carrots Farm", template.render!("content" => drop)

    product.update!(producer: nil)
    drop = Liquid::BasketContentDrop.new(basket, basket.contents.first)

    assert_nil drop.producer
  end

  test "formats quantity in kg or converts sub-kg quantities to g" do
    travel_to "2024-04-01"
    basket = baskets(:jane_1)
    product = basket_content_products(:carrots)

    heavy = create_basket_content(
      delivery: basket.delivery,
      product: product,
      basket_size_ids_quantities: { large_id => 1500 },
      depots: Depot.all,
      unit: "kg")
    drop = Liquid::BasketContentDrop.new(basket, heavy)
    assert_equal "kg", drop.unit
    assert_equal "1.5\u202Fkg", drop.quantity

    light = create_basket_content(
      delivery: basket.delivery,
      product: product,
      basket_size_ids_quantities: { large_id => 500 },
      depots: Depot.all,
      unit: "kg")
    drop = Liquid::BasketContentDrop.new(basket, light)
    assert_equal "kg", drop.unit
    assert_equal "500 g", drop.quantity
  end

  test "formats pc quantities, prices, unit prices, and product_url" do
    travel_to "2024-04-01"
    basket = baskets(:jane_1)
    product = basket_content_products(:cucumbers)
    product.update!(url: "https://example.test/cucumbers")

    content = create_basket_content(
      delivery: basket.delivery,
      product: product,
      basket_size_ids_quantities: { large_id => 3 },
      depots: Depot.all,
      unit_price: 2.5,
      unit: "pc")

    drop = Liquid::BasketContentDrop.new(basket, content)
    assert_equal "pc", drop.unit
    assert_equal "3\u202Fpc", drop.quantity
    assert_equal "CHF\u00A07.50", drop.price
    assert_equal "CHF\u00A02.50/\u202Fpc", drop.unit_price
    assert_equal "https://example.test/cucumbers", drop.product_url

    content.update!(unit_price: nil)
    product.update!(url: nil)
    drop = Liquid::BasketContentDrop.new(basket, content)
    assert_nil drop.price
    assert_nil drop.unit_price
    assert_nil drop.product_url
  end

  test "handles nil or missing basket_quantity gracefully" do
    travel_to "2024-04-01"
    basket = baskets(:jane_1) # large basket
    content = create_basket_content(
      delivery: basket.delivery,
      product: basket_content_products(:carrots),
      basket_size_ids_quantities: { small_id => 500 },
      depots: Depot.all,
      unit_price: 4.0,
      unit: "kg")

    drop = Liquid::BasketContentDrop.new(basket, content)
    assert_equal "0 g", drop.quantity
    assert_equal "CHF\u00A00.00", drop.price
    assert_equal "CHF\u00A04.00/\u202Fkg", drop.unit_price

    content.basket_quantities = nil
    content.unit_price = nil
    drop = Liquid::BasketContentDrop.new(basket, content)
    assert_equal "0 g", drop.quantity
    assert_nil drop.price
    assert_nil drop.unit_price
  end
end
