# frozen_string_literal: true

require "test_helper"
require "rubyXL"
require "stringio"

class XLSX::BillingTest < ActiveSupport::TestCase
  def workbook_for(year = 2024)
    RubyXL::Parser.parse_buffer(StringIO.new(XLSX::Billing.new(year).data))
  end

  test "writes invoice and payment totals as currency numbers, including zeros" do
    travel_to "2024-04-01"
    sheet = workbook_for.worksheets.first
    rows = sheet.sheet_data.rows.compact
    invoices = rows.find { |row| row[0]&.value == Invoice.model_name.human(count: 2) }
    payments = rows.find { |row| row[0]&.value == Payment.model_name.human(count: 2) }
    adjustments = rows.find { |row|
      row[0]&.value == "#{I18n.t("billing.adjustments")}: #{Basket.model_name.human(count: 2)}"
    }
    format = "[\$#{Current.org.currency_code}] #,##0.00;[\$#{Current.org.currency_code}] -#,##0.00"

    assert_equal Invoice.not_canceled.during_year(2024).sum(:amount).to_f, invoices[2].value
    assert_nil invoices[2].datatype
    assert_equal format, invoices[2].number_format.format_code
    assert_equal Payment.during_year(2024).not_ignored.sum(:amount).to_f, payments[2].value
    assert_equal 0, adjustments[2].value
    assert_equal format, adjustments[2].number_format.format_code
  end

  test "keeps unit prices at three decimals and follows the organization currency" do
    travel_to "2024-04-01"
    Current.org.update!(currency_code: "EUR")
    basket_sizes(:small).update!(price: 10.125)
    sheet = workbook_for.worksheets.first
    row = sheet.sheet_data.rows.compact.find { |cells| cells[0]&.value&.include?(basket_sizes(:small).name) }

    assert_equal 10.125, row[1].value
    assert_equal "[\$€] #,##0.000;-[\$€] #,##0.000", row[1].number_format.format_code
    assert_equal "[\$€] #,##0.00;-[\$€] #,##0.00", row[2].number_format.format_code

    I18n.with_locale(:de) do
      de_sheet = workbook_for.worksheets.first
      de_row = de_sheet.sheet_data.rows.compact.find { |cells| cells[0]&.value&.include?(basket_sizes(:small).name) }

      assert_equal "#,##0.000 [\$€];-#,##0.000 [\$€]", de_row[1].number_format.format_code
      assert_equal "#,##0.00 [\$€];-#,##0.00 [\$€]", de_row[2].number_format.format_code
    end

    I18n.with_locale(:nl) do
      nl_sheet = workbook_for.worksheets.first
      nl_row = nl_sheet.sheet_data.rows.compact.find { |cells| cells[0]&.value&.include?(basket_sizes(:small).name) }

      assert_equal "[\$€] #,##0.00;[\$€] -#,##0.00", nl_row[2].number_format.format_code
    end
  end

  test "includes VAT, price reductions, previsional invoicing, cross-year invoices, and filename" do
    travel_to "2024-04-01 09:05"
    org(
      features: Current.org.features | [ "vat" ],
      vat_number: "CHE-123.456.789",
      vat_membership_rate: 2.6)

    invoices(:bob_membership).update_columns(vat_rate: 2.6, vat_amount: 0.48)
    Invoice.create!(
      member: members(:john),
      entity: memberships(:john_past),
      date: Date.new(2024, 4, 1),
      membership_amount_fraction: 5,
      memberships_amount_description: "Cross-year adjustment")

    reduction = PriceReduction.create!(names: { en: "Solidarity" }, fixed_amount: 15)
    MembershipPriceReduction.create!(
      membership: memberships(:jane),
      price_reduction: reduction,
      amount: 15)

    memberships(:jane).update_column(:previsional_invoicing_amounts, { "2024-06" => 100.0, "2024-09" => 90.0 })

    billing = XLSX::Billing.new(2024)
    assert_equal "acme-#{I18n.t("billing.title").parameterize}-20240401-09h05.xlsx", billing.filename

    rows = RubyXL::Parser.parse_buffer(StringIO.new(billing.data)).worksheets.first.sheet_data.rows.compact
    row_for = ->(label) { rows.find { |r| r[0]&.value == label } }

    assert_equal(-15.0, row_for.call(PriceReduction.model_name.human)[2].value)

    cross_year_label = "#{Invoice.model_name.human(count: 2)}: #{Membership.model_name.human(count: 2)} (#{Current.org.fiscal_year_for(2023)})"
    assert_equal 40.0, row_for.call(cross_year_label)[2].value

    assert_in_delta 1.49, row_for.call(I18n.t("billing.vat_amount"))[2].value, 0.001
    assert_equal 99.0, row_for.call(I18n.t("billing.amount_with_vat"))[2].value
    assert_in_delta 97.51, row_for.call(I18n.t("billing.amount_without_vat"))[2].value, 0.001

    t_previsional = I18n.t("billing.remaining_memberships")
    assert_equal 100.0, row_for.call("#{t_previsional}: #{Billing::PrevisionalInvoicing.month_label("2024-06")}")[2].value
    assert_equal 90.0, row_for.call("#{t_previsional}: #{Billing::PrevisionalInvoicing.month_label("2024-09")}")[2].value
    assert_equal 190.0, row_for.call(t_previsional)[2].value
  end

  test "includes shop_worksheet for invoiced orders when shop is enabled and skips it when disabled" do
    travel_to "2024-04-01"
    tag = Shop::Tag.create!(names: { en: "Organic" })
    shop_products(:bread).tags << tag

    invoiced_1 = create_shop_order(
      member: members(:jane),
      delivery: deliveries(:thursday_1),
      depot: depots(:bakery),
      amount_percentage: 10,
      items_attributes: {
        "0" => { product_variant_id: shop_product_variants(:bread_500).id, quantity: 2 }
      })
    invoiced_1.update_columns(state: "invoiced")

    invoiced_2 = create_shop_order(
      member: members(:bob),
      delivery: deliveries(:thursday_2),
      depot: depots(:farm),
      items_attributes: {
        "0" => { product_variant_id: shop_product_variants(:bread_500).id, quantity: 1 },
        "1" => { product_variant_id: shop_product_variants(:oil_500).id, quantity: 1 }
      })
    invoiced_2.update_columns(state: "invoiced")

    workbook = workbook_for
    assert_equal [ I18n.t("billing.title"), I18n.t("shop.title") ], workbook.worksheets.map(&:sheet_name)

    shop_rows = workbook.worksheets.second.sheet_data.rows.compact.map { |r| r.cells.map { |c| c&.value } }
    assert_equal [
      Shop::Product.model_name.human(count: 1),
      Shop::ProductVariant.model_name.human(count: 1),
      Producer.model_name.human(count: 1),
      Shop::Tag.model_name.human(count: 2),
      Shop::OrderItem.human_attribute_name(:quantity),
      Invoice.human_attribute_name(:total)
    ], shop_rows.first

    # Pending fixture order shop_orders(:john) (1x bread_500) must be excluded.
    # bread_500: (2 * 5 * 1.10) + (1 * 5) = 16.0
    bread_row = shop_rows.find { |r| r[0] == "Bread" }
    assert_equal [ "Bread", "500g", "Farm", "Organic", 3, 16.0 ], bread_row

    oil_row = shop_rows.find { |r| r[0] == "Oil" }
    assert_equal [ "Oil", "Olive 500ml", NullProducer.instance.name, nil, 1, 6.0 ], oil_row

    org(features: Current.org.features - [ :shop ])
    assert_equal [ I18n.t("billing.title") ], workbook_for.worksheets.map(&:sheet_name)
  end
end
