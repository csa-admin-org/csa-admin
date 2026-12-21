# frozen_string_literal: true

require "test_helper"
require "rubyXL"
require "stringio"

class XLSX::BasketContentTest < ActiveSupport::TestCase
  def workbook_for(delivery)
    RubyXL::Parser.parse_buffer(StringIO.new(XLSX::BasketContent.new(delivery).data))
  end

  def rows_for(sheet)
    sheet.sheet_data.rows.compact.map do |row|
      row.cells.map { |cell| cell&.value }
    end
  end

  def column_index(rows, basket_size)
    rows.first.index("#{basket_size.name} - #{Basket.model_name.human(count: 2)}")
  end

  def config(small: 0, medium: 0, large: 0)
    baskets(:bob_1).update_column(:quantity, small)
    baskets(:john_1).update_column(:quantity, medium)
    baskets(:anna_1).update_column(:quantity, large)
  end

  test "does not export basket counts for sizes without product quantity" do
    delivery = deliveries(:monday_1)
    create_basket_content(
      delivery: delivery,
      product: basket_content_products(:carrots),
      basket_size_ids_quantities: { small_id => 100 },
      depots: Depot.all,
      unit: "pc")

    workbook = workbook_for(delivery)
    summary_rows = rows_for(workbook.worksheets.find { |sheet| sheet.sheet_name == I18n.t("delivery.summary") })
    farm_rows = rows_for(workbook.worksheets.find { |sheet| sheet.sheet_name == depots(:farm).name })

    summary_medium_count_column = column_index(summary_rows, basket_sizes(:medium))
    farm_medium_count_column = column_index(farm_rows, basket_sizes(:medium))

    assert_equal 0, summary_rows.second[summary_medium_count_column]
    assert_equal 0, farm_rows.second[farm_medium_count_column]
    assert_equal 0, farm_rows.second[farm_medium_count_column + 2]
  end

  test "writes money as numbers and rounds quantities to three decimals" do
    delivery = deliveries(:monday_1)
    create_basket_content(
      delivery: delivery,
      product: basket_content_products(:carrots),
      basket_size_ids_quantities: { small_id => 100, medium_id => 300 },
      depots: Depot.all,
      unit: "kg",
      unit_price: 1.2)

    workbook = workbook_for(delivery)
    summary = workbook.worksheets.find { |sheet| sheet.sheet_name == I18n.t("delivery.summary") }
    farm = workbook.worksheets.find { |sheet| sheet.sheet_name == depots(:farm).name }
    rows = rows_for(summary)
    price_column = rows.first.index("#{basket_sizes(:small).name} - #{BasketContent.human_attribute_name(:price)}")
    unit_price_column = rows.first.index(BasketContent.human_attribute_name(:unit_price))
    quantity_column = rows.first.index(BasketContent.human_attribute_name(:quantity))
    cell = summary[1][price_column]
    farm_cell = farm[1][price_column]

    assert_equal 0.12, cell.value
    assert_nil cell.datatype
    assert_equal "[$CHF] #,##0.00;[$CHF] -#,##0.00", cell.number_format.format_code
    assert_equal 1.2, summary[1][unit_price_column].value
    assert_nil farm_cell.datatype
    assert_equal 0, farm[1][rows.first.index("#{basket_sizes(:small).name} - #{Basket.model_name.human(count: 2)}")].value
    assert_equal 0.3, summary[1][rows.first.index("#{basket_sizes(:medium).name} - #{BasketContent.human_attribute_name(:basket_quantity)}")].value
    assert_equal "0.000", summary[1][quantity_column].number_format.format_code
  end

  test "adds a producers sheet for the delivery with amounts and percentages" do
    config(small: 2, medium: 1)
    delivery = deliveries(:monday_1)
    farm = producers(:farm)
    garden = Producer.create!(name: "Garden")
    basket_content_products(:carrots).update!(producer: farm)
    basket_content_products(:cucumbers).update!(producer: garden)
    create_basket_content(
      product: basket_content_products(:carrots),
      delivery: delivery,
      basket_size_ids_quantities: { small_id => 500, medium_id => 1000 },
      unit: "kg",
      unit_price: 4)
    create_basket_content(
      product: basket_content_products(:cucumbers),
      delivery: delivery,
      basket_size_ids_quantities: { small_id => 2, medium_id => 1 },
      unit: "pc",
      unit_price: 3)

    sheet = workbook_for(delivery).worksheets.find { |ws| ws.sheet_name == Producer.model_name.human(count: 2) }
    rows = rows_for(sheet)

    assert_equal [
      Producer.model_name.human,
      I18n.t("basket_content.producers.amount"),
      I18n.t("attributes.amount_percentage")
    ], rows.first
    assert_equal [ "Garden", 15, 0.65 ], rows.second
    assert_equal [ "Farm", 8, 0.35 ], rows.third
    assert_equal [ I18n.t("attributes.total"), 23, 1 ], rows.fourth
    assert_nil sheet[1][1].datatype
    assert_equal "[$CHF] #,##0.00;[$CHF] -#,##0.00", sheet[1][1].number_format.format_code
    assert_equal "0%", sheet[1][2].number_format.format_code
    assert sheet[3][0].is_bolded
  end

  test "skips the producers sheet without a priced producer" do
    delivery = deliveries(:monday_1)
    create_basket_content(
      delivery: delivery,
      basket_size_ids_quantities: { small_id => 1 },
      unit: "pc",
      unit_price: 2)

    names = workbook_for(delivery).worksheets.map(&:sheet_name)

    assert_not_includes names, Producer.model_name.human(count: 2)
  end

  test "producer sheet uses the current locale" do
    delivery = deliveries(:monday_1)
    basket_content_products(:carrots).update!(producer: producers(:farm))
    create_basket_content(
      delivery: delivery,
      product: basket_content_products(:carrots),
      basket_size_ids_quantities: { small_id => 500 },
      unit: "kg",
      unit_price: 2)

    I18n.with_locale(:fr) do
      names = workbook_for(delivery).worksheets.map(&:sheet_name)

      assert_includes names, "Producteurs"
    end
  end

  test "exports producer next to the product name" do
    delivery = deliveries(:monday_1)
    product = basket_content_products(:carrots)
    product.update!(producer: producers(:farm))
    create_basket_content(
      delivery: delivery,
      product: product,
      basket_size_ids_quantities: { small_id => 100 },
      depots: Depot.all,
      unit: "pc")

    rows = rows_for(workbook_for(delivery).worksheets.first)
    producer_column = rows.first.index(Producer.model_name.human)

    assert producer_column
    assert_equal "Farm", rows.second[producer_column]

    product.update!(producer: nil)
    blank_rows = rows_for(workbook_for(delivery).worksheets.first)

    assert_nil blank_rows.second[producer_column]
  end

  test "sets thin borders on all cells across summary, depot, and producers sheets" do
    delivery = deliveries(:monday_1)
    product = basket_content_products(:carrots)
    product.update!(producer: producers(:farm))
    create_basket_content(
      delivery: delivery,
      product: product,
      basket_size_ids_quantities: { small_id => 100, medium_id => 200 },
      depots: Depot.all,
      unit: "kg",
      unit_price: 2.5)

    workbook = workbook_for(delivery)

    workbook.worksheets.each do |sheet|
      sheet.sheet_data.rows.compact.each do |row|
        row.cells.each do |cell|
          next unless cell

          %i[top bottom left right].each do |side|
            assert_equal "thin", cell.get_border(side),
              "Expected #{side} thin border on #{sheet.sheet_name} cell (#{cell.row}, #{cell.column})"
          end
        end
      end
    end
  end

  test "includes delivery date and localized ISO week in print header across locales without shifting data" do
    delivery = deliveries(:monday_1) # 2024-04-01 -> ISO week 14
    product = basket_content_products(:carrots)
    product.update!(producer: producers(:farm))
    create_basket_content(
      delivery: delivery,
      product: product,
      basket_size_ids_quantities: { small_id => 100 },
      depots: Depot.all,
      unit: "kg",
      unit_price: 2)

    expected_by_locale = {
      en: [ "1 April 2024", "1 Apr–7 Apr", "W14" ],
      fr: [ "1 avril 2024", "1 Avr–7 Avr", "S14" ],
      de: [ "1. April 2024", "1. Apr–7. Apr", "KW 14" ],
      it: [ "1 aprile 2024", "1 apr–7 apr", "S14" ],
      nl: [ "1 april 2024", "1 apr–7 apr", "W14" ]
    }

    expected_by_locale.each do |locale, (expected_date, expected_range, expected_week)|
      I18n.with_locale(locale) do
        workbook = workbook_for(delivery)
        summary_sheet, week_sheet, *other_sheets = workbook.worksheets
        sheets = [ summary_sheet, *other_sheets ]
        assert sheets.size >= 3

        sheets.each do |sheet|
          header = sheet.header_footer&.odd_header&.value
          assert header.present?, "Expected print header on #{sheet.sheet_name} (#{locale})"
          assert_includes header, "#{expected_date} · #{expected_week}"
        end
        assert_includes week_sheet.header_footer.odd_header.value, "#{expected_range} · #{expected_week}"

        summary_rows = rows_for(workbook.worksheets.first)
        assert_equal BasketContent::Product.model_name.human(count: 2), summary_rows.first.first
        assert_equal "Carrots", summary_rows.second.first
      end
    end
  end

  test "skips the week sheet when the ISO week has only one delivery" do
    deliveries(:thursday_1).destroy!
    delivery = deliveries(:monday_1)
    basket_content_products(:carrots).update!(producer: producers(:farm))
    create_basket_content(
      delivery: delivery,
      product: basket_content_products(:carrots),
      basket_size_ids_quantities: { small_id => 500 },
      unit: "kg",
      unit_price: 2)

    workbook = workbook_for(delivery)

    assert_equal [
      I18n.t("delivery.summary"),
      depots(:farm).name,
      depots(:home).name,
      depots(:bakery).name,
      Producer.model_name.human(count: 2)
    ], workbook.worksheets.map(&:sheet_name)
  end

  test "places the week sheet right after summary without changing existing sheets" do
    monday = deliveries(:monday_1)
    thursday = deliveries(:thursday_1)
    basket_content_products(:carrots).update!(producer: producers(:farm))
    create_basket_content(
      delivery: monday,
      product: basket_content_products(:carrots),
      basket_size_ids_quantities: { small_id => 500, medium_id => 1000 },
      unit: "kg",
      unit_price: 4)
    create_basket_content(
      delivery: thursday,
      product: basket_content_products(:cucumbers),
      basket_size_ids_quantities: { large_id => 2 },
      unit: "pc",
      unit_price: 3)

    workbook = workbook_for(monday)
    names = workbook.worksheets.map(&:sheet_name)

    assert_equal [
      I18n.t("delivery.summary"),
      monday.display_cweek,
      depots(:farm).name,
      depots(:home).name,
      depots(:bakery).name,
      Producer.model_name.human(count: 2)
    ], names

    summary_rows = rows_for(workbook.worksheets.first)
    assert_equal 2, summary_rows.size
    assert_equal "Carrots", summary_rows.second.first
  end

  test "builds the week sheet with product union, day columns, quantities, formulas, and totals" do
    monday = deliveries(:monday_1)
    thursday = deliveries(:thursday_1)
    apples = BasketContent::Product.create!(name: "Apples", unit: "kg")

    create_basket_content(
      delivery: monday,
      product: apples,
      basket_size_ids_quantities: { medium_id => 250 },
      unit: "kg")
    create_basket_content(
      delivery: monday,
      product: basket_content_products(:carrots),
      basket_size_ids_quantities: { small_id => 500, medium_id => 1000 },
      unit: "kg")
    create_basket_content(
      delivery: thursday,
      product: basket_content_products(:carrots),
      basket_size_ids_quantities: { large_id => 750 },
      unit: "kg")
    create_basket_content(
      delivery: thursday,
      product: basket_content_products(:cucumbers),
      basket_size_ids_quantities: { large_id => 3 },
      unit: "pc")

    monday_workbook = workbook_for(monday)
    summary = monday_workbook.worksheets.first
    week = monday_workbook.worksheets.second
    rows = rows_for(week)

    assert_equal "W14", week.sheet_name
    assert_equal [
      BasketContent::Product.model_name.human(count: 2),
      BasketContent.human_attribute_name(:unit),
      I18n.l(monday.date, format: :medium),
      I18n.l(thursday.date, format: :medium),
      I18n.t("attributes.total")
    ], rows.first

    assert_equal [ "Apples", "kg", 0.25, 0, 0.25 ], rows[1]
    assert_equal [ "Carrots", "kg", 1.5, 0.75, 2.25 ], rows[2]
    assert_equal [ "Cucumbers", "piece", 0, 3, 3 ], rows[3]

    summary_rows = rows_for(summary)
    summary_qty_col = summary_rows.first.index(BasketContent.human_attribute_name(:quantity))
    assert_equal summary_rows[2][summary_qty_col], rows[2][2]

    (1..3).each do |row_index|
      (2..4).each do |col_index|
        cell = week[row_index][col_index]
        assert_nil cell.datatype
        assert_equal "0.000", cell.number_format.format_code
      end
      total_cell = week[row_index][4]
      assert_equal "SUM(C#{row_index + 1}:D#{row_index + 1})", total_cell.formula.expression
      assert total_cell.is_bolded
    end

    thursday_week = workbook_for(thursday).worksheets.second
    assert_equal rows, rows_for(thursday_week)
  end

  test "sums multiple basket contents for the same product and unit on one delivery" do
    monday = deliveries(:monday_1)
    thursday = deliveries(:thursday_1)

    create_basket_content(
      delivery: monday,
      product: basket_content_products(:carrots),
      depots: [ depots(:farm) ],
      basket_size_ids_quantities: { medium_id => 500 },
      unit: "kg")
    create_basket_content(
      delivery: monday,
      product: basket_content_products(:carrots),
      depots: [ depots(:bakery) ],
      basket_size_ids_quantities: { large_id => 1000 },
      unit: "kg")
    create_basket_content(
      delivery: thursday,
      product: basket_content_products(:carrots),
      depots: [ depots(:bakery) ],
      basket_size_ids_quantities: { large_id => 250 },
      unit: "kg")

    rows = rows_for(workbook_for(monday).worksheets.second)

    assert_equal 2, rows.size
    assert_equal [ "Carrots", "kg", 1.5, 0.25, 1.75 ], rows[1]
  end

  test "separates rows when a product appears with different units across days" do
    monday = deliveries(:monday_1)
    thursday = deliveries(:thursday_1)
    carrots_pc = BasketContent::Product.create!(name: "Carrots", unit: "pc")

    create_basket_content(
      delivery: monday,
      product: basket_content_products(:carrots),
      basket_size_ids_quantities: { small_id => 500 },
      unit: "kg")
    create_basket_content(
      delivery: thursday,
      product: carrots_pc,
      basket_size_ids_quantities: { large_id => 4 },
      unit: "pc")

    create_basket_content(
      delivery: monday,
      product: basket_content_products(:cucumbers),
      basket_size_ids_quantities: { small_id => 2 },
      unit: "pc")
    thursday_cucumbers = create_basket_content(
      delivery: thursday,
      product: basket_content_products(:cucumbers),
      basket_size_ids_quantities: { large_id => 1 },
      unit: "pc")
    thursday_cucumbers.update_column(:unit, "kg")

    rows = rows_for(workbook_for(monday).worksheets.second)

    assert_equal [
      [ "Carrots", "kg", 0.5, 0, 0.5 ],
      [ "Carrots", "piece", 0, 4, 4 ],
      [ "Cucumbers", "kg", 0, 1, 1 ],
      [ "Cucumbers", "piece", 2, 0, 2 ]
    ], rows[1..]
  end

  test "groups deliveries across a year-boundary ISO week" do
    travel_to "2024-06-01" do
      Current.reset
      prev_week = Delivery.create!(date: Date.new(2024, 12, 29))
      monday = Delivery.create!(date: Date.new(2024, 12, 30))
      thursday = Delivery.create!(date: Date.new(2025, 1, 2))
      next_week = Delivery.create!(date: Date.new(2025, 1, 6))

      [ prev_week, monday, thursday, next_week ].each do |delivery|
        membership = delivery.date.year == 2024 ? memberships(:john) : memberships(:john_future)
        Basket.create!(
          membership: membership,
          delivery: delivery,
          basket_size: basket_sizes(:medium),
          depot: depots(:farm))
      end

      beets = BasketContent::Product.create!(name: "Beets", unit: "kg")
      leeks = BasketContent::Product.create!(name: "Leeks", unit: "pc")

      create_basket_content(
        delivery: prev_week,
        product: beets,
        basket_size_ids_quantities: { medium_id => 1000 },
        unit: "kg")
      create_basket_content(
        delivery: monday,
        product: basket_content_products(:carrots),
        basket_size_ids_quantities: { medium_id => 500 },
        unit: "kg")
      create_basket_content(
        delivery: thursday,
        product: basket_content_products(:carrots),
        basket_size_ids_quantities: { medium_id => 750 },
        unit: "kg")
      create_basket_content(
        delivery: thursday,
        product: basket_content_products(:cucumbers),
        basket_size_ids_quantities: { medium_id => 2 },
        unit: "pc")
      create_basket_content(
        delivery: next_week,
        product: leeks,
        basket_size_ids_quantities: { medium_id => 3 },
        unit: "pc")

      [ monday, thursday ].each do |delivery|
        sheet = workbook_for(delivery).worksheets.second
        rows = rows_for(sheet)

        assert_equal "W1", sheet.sheet_name
        assert_equal [
          BasketContent::Product.model_name.human(count: 2),
          BasketContent.human_attribute_name(:unit),
          I18n.l(monday.date, format: :medium),
          I18n.l(thursday.date, format: :medium),
          I18n.t("attributes.total")
        ], rows.first
        assert_equal [
          [ "Carrots", "kg", 0.5, 0.75, 1.25 ],
          [ "Cucumbers", "piece", 0, 2, 2 ]
        ], rows[1..]
      end
    end
  ensure
    Current.reset
  end

  test "localizes the week sheet name, headings, and day columns across all locales" do
    monday = deliveries(:monday_1)
    thursday = deliveries(:thursday_1)
    create_basket_content(
      delivery: monday,
      product: basket_content_products(:carrots),
      basket_size_ids_quantities: { small_id => 500 },
      unit: "kg")

    expected = {
      en: { sheet: "W14", total: "Total" },
      fr: { sheet: "S14", total: "Total" },
      de: { sheet: "KW 14", total: "Gesamt" },
      it: { sheet: "S14", total: "Totale" },
      nl: { sheet: "W14", total: "Totaal" }
    }

    expected.each do |locale, labels|
      I18n.with_locale(locale) do
        sheet = workbook_for(monday).worksheets.second
        headers = rows_for(sheet).first

        assert_equal labels[:sheet], sheet.sheet_name
        assert_operator sheet.sheet_name.length, :<=, 31
        assert_equal [
          BasketContent::Product.model_name.human(count: 2),
          BasketContent.human_attribute_name(:unit),
          I18n.l(monday.date, format: :medium),
          I18n.l(thursday.date, format: :medium),
          labels[:total]
        ], headers
      end
    end
  end

  test "avoids N+1 queries across depots, basket sizes, and producers" do
    delivery = deliveries(:monday_1)
    baseline_extra_depot = Depot.create!(name: "Baseline Extra Depot", price: 0, visible: true)
    baseline_member = create_member(name: "Baseline Extra Member")
    baseline_membership = create_membership(
      member: baseline_member,
      depot: baseline_extra_depot,
      basket_size: basket_sizes(:medium),
      delivery_cycle: delivery_cycles(:all),
      started_on: "2024-01-01",
      ended_on: "2024-12-31")
    baseline_membership.baskets.find_by!(delivery: delivery).update_column(:quantity, 2)

    basket_content_products(:carrots).update!(producer: producers(:farm))
    create_basket_content(
      delivery: delivery,
      product: basket_content_products(:carrots),
      basket_size_ids_quantities: { small_id => 500, medium_id => 1000 },
      depots: [ depots(:farm), depots(:bakery) ],
      unit: "kg",
      unit_price: 2.5)

    delivery.reload
    baseline_queries = collect_sql_queries {
      ApplicationRecord.uncached { XLSX::BasketContent.new(delivery).data }
    }

    extra_depots = 4.times.map { |i| Depot.create!(name: "Extra Depot #{i}", price: 0, visible: true) }
    extra_depots.each_with_index do |depot, i|
      member = create_member(name: "Extra Member #{i}")
      membership = create_membership(
        member: member,
        depot: depot,
        basket_size: basket_sizes(:medium),
        delivery_cycle: delivery_cycles(:all),
        started_on: "2024-01-01",
        ended_on: "2024-12-31")
      membership.baskets.find_by!(delivery: delivery).update_column(:quantity, 2)
    end

    all_depots = Depot.all.to_a
    4.times do |i|
      producer = Producer.create!(name: "Extra Producer #{i}")
      product = BasketContent::Product.create!(name: "Extra Product #{i}", unit: "kg", producer: producer)
      create_basket_content(
        delivery: delivery,
        product: product,
        basket_size_ids_quantities: { small_id => 250, medium_id => 500 },
        depots: all_depots,
        unit: "kg",
        unit_price: 3.0 + i)
    end

    expanded_data = nil
    delivery.reload
    expanded_queries = collect_sql_queries {
      expanded_data = ApplicationRecord.uncached { XLSX::BasketContent.new(delivery).data }
    }

    assert_equal baseline_queries.size, expanded_queries.size,
      "Expected constant query count, got #{expanded_queries.size} vs #{baseline_queries.size}:\n#{expanded_queries.join("\n")}"

    workbook = RubyXL::Parser.parse_buffer(StringIO.new(expanded_data))
    sheet_names = workbook.worksheets.map(&:sheet_name)
    extra_depots.each do |depot|
      assert_includes sheet_names, depot.name
    end
  end

  test "includes depot worksheet when depot only has active baskets of unpaid basket sizes" do
    delivery = deliveries(:monday_1)
    unpaid_size = BasketSize.create!(name: "Free", price: 0)
    unpaid_depot = Depot.create!(name: "Unpaid Only Depot", price: 0, visible: true)
    zero_depot = Depot.create!(name: "Zero Quantity Depot", price: 0, visible: true)

    member_unpaid = create_member(name: "Unpaid Member")
    unpaid_membership = create_membership(
      member: member_unpaid,
      depot: unpaid_depot,
      basket_size: unpaid_size,
      delivery_cycle: delivery_cycles(:all),
      started_on: "2024-01-01",
      ended_on: "2024-12-31")
    unpaid_membership.baskets.find_by!(delivery: delivery).update_column(:quantity, 1)

    member_zero = create_member(name: "Zero Member")
    zero_membership = create_membership(
      member: member_zero,
      depot: zero_depot,
      basket_size: basket_sizes(:medium),
      delivery_cycle: delivery_cycles(:all),
      started_on: "2024-01-01",
      ended_on: "2024-12-31")
    zero_membership.baskets.find_by!(delivery: delivery).update_column(:quantity, 0)

    create_basket_content(
      delivery: delivery,
      product: basket_content_products(:carrots),
      basket_size_ids_quantities: { small_id => 500 },
      depots: Depot.all,
      unit: "kg",
      unit_price: 2)

    names = workbook_for(delivery).worksheets.map(&:sheet_name)

    assert_includes names, unpaid_depot.name
    assert_not_includes names, zero_depot.name
  end

  test "preserves cell styling across headers, alignments, borders, formats, bold totals, and wrapped text" do
    delivery = deliveries(:monday_1)
    basket_content_products(:carrots).update!(producer: producers(:farm))
    multiline_product = BasketContent::Product.create!(name: "Heirloom\nTomatoes", unit: "kg")

    create_basket_content(
      delivery: delivery,
      product: basket_content_products(:carrots),
      basket_size_ids_quantities: { small_id => 500, medium_id => 1000 },
      depots: [ depots(:farm), depots(:bakery) ],
      unit: "kg",
      unit_price: 2.5)
    create_basket_content(
      delivery: delivery,
      product: multiline_product,
      basket_size_ids_quantities: { small_id => 250 },
      depots: Depot.all,
      unit: "kg",
      unit_price: nil)

    workbook = workbook_for(delivery)
    summary = workbook.worksheets.find { |ws| ws.sheet_name == I18n.t("delivery.summary") }
    week = workbook.worksheets.find { |ws| ws.sheet_name == delivery.display_cweek }
    producers_sheet = workbook.worksheets.find { |ws| ws.sheet_name == Producer.model_name.human(count: 2) }

    # Header styling
    assert summary[0][0].is_bolded
    assert_equal "left", summary[0][0].horizontal_alignment
    assert summary[0][3].is_bolded
    assert_equal "right", summary[0][3].horizontal_alignment

    # Data cells: single-line vs multi-line wrap, alignment, and nil vs non-nil number format
    assert_not summary[1][0].is_bolded
    assert_equal "left", summary[1][0].horizontal_alignment
    assert_not summary[1][0].text_wrap
    assert_equal "right", summary[1][3].horizontal_alignment
    assert_equal "[$CHF] #,##0.00;[$CHF] -#,##0.00", summary[1][3].number_format.format_code

    assert summary[2][0].text_wrap
    assert_nil summary[2][3].value
    assert_nil summary[2][3].number_format

    # Week total cell: bold, right-aligned, formatted, and bordered
    total_cell = week[1][4]
    assert total_cell.is_bolded
    assert_equal "right", total_cell.horizontal_alignment
    assert_equal "0.000", total_cell.number_format.format_code
    %i[top bottom left right].each do |side|
      assert_equal "thin", total_cell.get_border(side)
    end

    # Producers total row: bold, right-aligned, formatted, and bordered
    total_row_index = producers_sheet.sheet_data.rows.compact.size - 1
    assert producers_sheet[total_row_index][0].is_bolded
    assert producers_sheet[total_row_index][1].is_bolded
    assert_equal "right", producers_sheet[total_row_index][1].horizontal_alignment
    assert_equal "[$CHF] #,##0.00;[$CHF] -#,##0.00", producers_sheet[total_row_index][1].number_format.format_code
    assert_equal "0%", producers_sheet[total_row_index][2].number_format.format_code
  end

  private

  def collect_sql_queries
    queries = []
    callback = ->(_name, _start, _finish, _id, payload) {
      sql = payload[:sql]
      queries << sql unless payload[:name] == "SCHEMA" || payload[:cached] || sql.match?(/\A(?:BEGIN|COMMIT|SAVEPOINT|RELEASE)/i)
    }
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") { yield }
    queries
  end
end
