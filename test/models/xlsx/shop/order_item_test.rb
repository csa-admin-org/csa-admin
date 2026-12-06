# frozen_string_literal: true

require "test_helper"
require "rubyXL"
require "stringio"

class XLSX::Shop::OrderItemTest < ActiveSupport::TestCase
  test "writes price and amount as currency numbers" do
    travel_to "2024-01-01"
    order = create_shop_order(
      member: members(:jane),
      delivery: deliveries(:thursday_1),
      items_attributes: {
        "0" => {
          product_variant_id: shop_product_variants(:bread_500).id,
          quantity: 3
        }
      })
    item = order.items.first
    workbook = RubyXL::Parser.parse_buffer(StringIO.new(XLSX::Shop::OrderItem.new(Shop::Order.where(id: order.id)).data))
    sheet = workbook.worksheets.first
    header = sheet[0].cells.map(&:value)
    price = header.index(Shop::OrderItem.human_attribute_name(:price))
    amount = header.index(Shop::OrderItem.human_attribute_name(:amount))
    quantity = header.index(Shop::OrderItem.human_attribute_name(:quantity))

    assert_equal item.item_price.to_f, sheet[1][price].value
    assert_equal item.amount.to_f, sheet[1][amount].value
    assert_equal 3, sheet[1][quantity].value
    assert_nil sheet[1][price].datatype
    assert_equal "[$CHF] #,##0.00;[$CHF] -#,##0.00", sheet[1][amount].number_format.format_code
    assert_equal "0.##", sheet[1][quantity].number_format.format_code
  end

  test "builds all-producers and per-producer sheets across multiple producers, and filters by producer" do
    travel_to "2024-01-01"
    garden = Producer.create!(name: "Garden")
    shop_products(:oil).update!(producer: garden)

    order = create_shop_order(
      member: members(:jane),
      delivery: deliveries(:thursday_1),
      depot: depots(:bakery),
      items_attributes: {
        "0" => { product_variant_id: shop_product_variants(:bread_500).id, quantity: 2 },
        "1" => { product_variant_id: shop_product_variants(:oil_500).id, quantity: 1 }
      })
    orders = Shop::Order.where(id: order.id)

    workbook = RubyXL::Parser.parse_buffer(StringIO.new(XLSX::Shop::OrderItem.new(orders).data))
    assert_equal [ I18n.t("shop.producers.all"), "Farm", "Garden" ], workbook.worksheets.map(&:sheet_name)

    all_rows = sheet_rows(workbook.worksheets[0])
    assert_includes all_rows.first, Producer.model_name.human
    assert_equal 3, all_rows.size

    farm_rows = sheet_rows(workbook.worksheets[1])
    assert_not_includes farm_rows.first, Producer.model_name.human
    assert_equal 2, farm_rows.size
    assert_equal "Bread", farm_rows[1][farm_rows.first.index(Shop::Product.model_name.human)]

    garden_rows = sheet_rows(workbook.worksheets[2])
    assert_not_includes garden_rows.first, Producer.model_name.human
    assert_equal 2, garden_rows.size
    assert_equal "Oil", garden_rows[1][garden_rows.first.index(Shop::Product.model_name.human)]

    filtered = RubyXL::Parser.parse_buffer(StringIO.new(XLSX::Shop::OrderItem.new(orders, garden).data))
    assert_equal [ "Garden" ], filtered.worksheets.map(&:sheet_name)
    assert_equal garden_rows, sheet_rows(filtered.worksheets.first)
  end

  test "filters orders by depot and builds filename from delivery dates" do
    travel_to "2024-01-01"
    order_bakery = create_shop_order(
      member: members(:jane),
      delivery: deliveries(:thursday_1),
      depot: depots(:bakery),
      items_attributes: {
        "0" => { product_variant_id: shop_product_variants(:bread_500).id, quantity: 1 }
      })
    order_farm = create_shop_order(
      member: members(:bob),
      delivery: deliveries(:monday_1),
      depot: depots(:farm),
      items_attributes: {
        "0" => { product_variant_id: shop_product_variants(:oil_500).id, quantity: 2 }
      })
    orders = Shop::Order.where(id: [ order_bakery.id, order_farm.id ])

    prefix = "#{I18n.t("shop.title").parameterize}-#{Shop::OrderItem.model_name.human(count: 2).parameterize}"

    unfiltered = XLSX::Shop::OrderItem.new(orders)
    assert_equal "#{prefix}-20240401-20240404.xlsx", unfiltered.filename

    depot_filtered = XLSX::Shop::OrderItem.new(orders, depot: depots(:bakery))
    assert_equal "#{prefix}-20240404.xlsx", depot_filtered.filename

    rows = sheet_rows(RubyXL::Parser.parse_buffer(StringIO.new(depot_filtered.data)).worksheets.first)
    assert_equal 2, rows.size
    assert_equal "Jane Doe", rows[1][rows.first.index(Member.model_name.human)]
  end

  test "formats fractional kg quantities with flexible quantity format" do
    travel_to "2024-01-01"
    shop_product_variants(:flour_wheat).update!(unit: "kg")
    order = create_shop_order(
      member: members(:jane),
      delivery: deliveries(:thursday_1),
      depot: depots(:bakery),
      items_attributes: {
        "0" => { product_variant_id: shop_product_variants(:flour_wheat).id, quantity: 1.5 }
      })
    item = order.items.first

    workbook = RubyXL::Parser.parse_buffer(StringIO.new(XLSX::Shop::OrderItem.new(Shop::Order.where(id: order.id)).data))
    sheet = workbook.worksheets.first
    header = sheet[0].cells.map(&:value)
    quantity_col = header.index(Shop::OrderItem.human_attribute_name(:quantity))
    amount_col = header.index(Shop::OrderItem.human_attribute_name(:amount))

    assert_equal 1.5, sheet[1][quantity_col].value
    assert_nil sheet[1][quantity_col].datatype
    assert_equal "0.##", sheet[1][quantity_col].number_format.format_code
    assert_equal item.amount.to_f, sheet[1][amount_col].value
  end

  private

  def sheet_rows(sheet)
    sheet.sheet_data.rows.compact.map { |row| row.cells.map { |cell| cell&.value } }
  end
end
