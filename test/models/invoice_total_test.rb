# frozen_string_literal: true

require "test_helper"
require "rubyXL"
require "stringio"

class InvoiceTotalTest < ActiveSupport::TestCase
  def create_new_member_fee_invoice(member: members(:jane), date: Date.new(2024, 5, 1), amount: 33)
    create_invoice(
      member: member,
      date: date,
      entity_type: "NewMemberFee",
      items_attributes: {
        "0" => { description: "Empty baskets", amount: amount }
      })
  end

  def xlsx_rows(year)
    workbook = RubyXL::Parser.parse_buffer(StringIO.new(XLSX::Billing.new(year).data))
    workbook.worksheets.first.sheet_data.rows.compact
  end

  test "includes NewMemberFee with zero price when feature is enabled and no fee invoices exist" do
    travel_to "2024-04-01"
    assert Current.org.feature?("new_member_fee")

    totals = InvoiceTotal.all(Current.fiscal_year)
    fee_total = totals.find { |t| t.scope == "NewMemberFee" }
    expected_href = Rails.application.routes.url_helpers.invoices_path(
      scope: :all,
      q: { entity_type_in: "NewMemberFee", during_year: 2024 })

    assert_not_nil fee_total
    assert_equal 0, fee_total.price
    assert_includes fee_total.title, I18n.t("invoices.entity_type.new_member_fee")
    assert_includes fee_total.title, CGI.escapeHTML(expected_href)
  end

  test "includes NewMemberFee in totals and stays consistent with PaymentTotal, XLSX::Billing, and Analytics::Billing" do
    travel_to "2024-05-01"
    paid_fee = create_new_member_fee_invoice(member: members(:jane), date: Date.new(2024, 5, 1), amount: 33)
    create_payment(member: members(:jane), invoice: paid_fee, amount: 33, date: Date.new(2024, 5, 2))
    create_new_member_fee_invoice(member: members(:anna), date: Date.new(2024, 5, 3), amount: 27)
    canceled_fee = create_new_member_fee_invoice(member: members(:martha), date: Date.new(2024, 5, 4), amount: 40)
    canceled_fee.mark_as_sent!
    canceled_fee.cancel!

    totals = InvoiceTotal.all(Current.fiscal_year)
    fee_total = totals.find { |t| t.scope == "NewMemberFee" }
    invoiced_subtotal = totals[-3]
    remaining = totals[-2]
    projected_total = totals[-1]

    assert_equal 60, fee_total.price
    assert_equal 119, invoiced_subtotal.price
    assert_equal invoiced_subtotal.price + remaining.price, projected_total.price

    payment_total = PaymentTotal.all(Current.fiscal_year).last
    assert_equal invoiced_subtotal.price, payment_total.price

    analytics_year = Analytics::Billing.new.for(2024)
    assert_equal fee_total.price, analytics_year.amounts_by_type["NewMemberFee"]
    assert_equal invoiced_subtotal.price, analytics_year.amount

    rows = xlsx_rows(2024)
    xlsx_fee = rows.find { |row| row[0]&.value == "#{Invoice.model_name.human(count: 2)}: #{I18n.t("invoices.entity_type.new_member_fee")}" }
    xlsx_total = rows.find { |row| row[0]&.value == Invoice.model_name.human(count: 2) }
    assert_equal fee_total.price.to_f, xlsx_fee[2].value
    assert_equal invoiced_subtotal.price.to_f, xlsx_total[2].value
  end

  test "includes NewMemberFee when feature is disabled if current-FY fee invoices exist" do
    travel_to "2024-05-01"
    create_new_member_fee_invoice(member: members(:jane), date: Date.new(2024, 5, 1), amount: 33)
    org(features: Current.org.features - [ :new_member_fee ])
    assert_not Current.org.feature?("new_member_fee")

    totals = InvoiceTotal.all(Current.fiscal_year)
    fee_total = totals.find { |t| t.scope == "NewMemberFee" }
    invoiced_subtotal = totals[-3]
    remaining = totals[-2]
    projected_total = totals[-1]

    assert_not_nil fee_total
    assert_equal 33, fee_total.price
    assert_equal 92, invoiced_subtotal.price
    assert_equal invoiced_subtotal.price + remaining.price, projected_total.price

    assert_equal invoiced_subtotal.price, PaymentTotal.all(Current.fiscal_year).last.price
    assert_equal invoiced_subtotal.price, Analytics::Billing.new.for(2024).amount
    xlsx_total = xlsx_rows(2024).find { |row| row[0]&.value == Invoice.model_name.human(count: 2) }
    assert_equal invoiced_subtotal.price.to_f, xlsx_total[2].value
  end

  test "excludes NewMemberFee when feature is disabled and only past-FY fee invoices exist" do
    travel_to "2024-05-01"
    create_new_member_fee_invoice(member: members(:jane), date: Date.new(2023, 5, 1), amount: 33)
    org(features: Current.org.features - [ :new_member_fee ])
    assert_not Current.org.feature?("new_member_fee")

    current_totals = InvoiceTotal.all(Current.fiscal_year)
    assert_nil current_totals.find { |t| t.scope == "NewMemberFee" }
    assert_equal 59, current_totals[-3].price

    past_fy = Current.org.fiscal_year_for(2023)
    past_totals = InvoiceTotal.all(past_fy)
    past_fee = past_totals.find { |t| t.scope == "NewMemberFee" }
    assert_not_nil past_fee
    assert_equal 33, past_fee.price
  end

  test "excludes NewMemberFee when feature is disabled and current-FY fee invoices are canceled" do
    travel_to "2024-05-01"
    canceled_fee = create_new_member_fee_invoice(member: members(:jane), date: Date.new(2024, 5, 1), amount: 33)
    canceled_fee.mark_as_sent!
    canceled_fee.cancel!
    org(features: Current.org.features - [ :new_member_fee ])

    totals = InvoiceTotal.all(Current.fiscal_year)
    assert_nil totals.find { |t| t.scope == "NewMemberFee" }
    assert_equal 59, totals[-3].price
  end
end
