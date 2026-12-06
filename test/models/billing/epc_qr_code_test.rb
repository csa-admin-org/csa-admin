# frozen_string_literal: true

require "test_helper"

class Billing::EPCQRCodeTest < ActiveSupport::TestCase
  test "builds EPC QR payload with expected fields and no BIC" do
    german_org(iban: "DE87200500001234567890", creditor_name: "Gläubiger GmbH")
    invoice = create_annual_fee_invoice(member: members(:anna))

    qr = Billing::EPCQRCode.new(invoice)
    lines = qr.instance_variable_get(:@code).payload.split("\n", -1)

    assert_equal [
      "BCD",
      "002",
      "1",
      "SCT",
      "",
      "Gläubiger GmbH",
      "DE87200500001234567890",
      "EUR30.0",
      "",
      "",
      invoice.reference.to_s
    ], lines
  end

  test "uses missing_amount after partial payment" do
    german_org
    invoice = create_annual_fee_invoice(member: members(:anna))
    create_payment(invoice: invoice, amount: 12.50)

    lines = payload_lines(invoice.reload)

    assert_equal "EUR17.5", lines[7]
  end

  test "omits amount when missing_amount is zero or invoice is overpaid" do
    german_org
    invoice = create_annual_fee_invoice(member: members(:anna))
    create_payment(invoice: invoice, amount: 30)

    assert_equal "", payload_lines(invoice.reload)[7]

    create_payment(invoice: invoice, amount: 5)

    assert_equal "", payload_lines(invoice.reload)[7]
  end

  test "truncates and sanitizes creditor_name over 70 characters" do
    german_org
    Current.org.update_columns(
      creditor_name: "Solidarische Landwirtschaft\n" + ("A" * 60))
    invoice = create_annual_fee_invoice(member: members(:anna))

    name_line = payload_lines(invoice)[5]

    assert_equal 70, name_line.length
    assert name_line.start_with?("Solidarische Landwirtschaft A")
    assert name_line.end_with?("...")
  end

  test "raises when organization IBAN is missing or invalid" do
    german_org
    invoice = create_annual_fee_invoice(member: members(:anna))
    Current.org.update_columns(iban: nil)

    assert_raises(ArgumentError) { Billing::EPCQRCode.new(invoice) }
  end

  test "generates SVG output via class and instance methods" do
    german_org
    invoice = create_annual_fee_invoice(member: members(:anna))

    svg = Billing::EPCQRCode.svg(invoice)

    assert_includes svg, "<svg"
    assert_includes svg, "</svg>"
    assert_equal svg, Billing::EPCQRCode.new(invoice).svg
  end

  private

  def payload_lines(invoice)
    Billing::EPCQRCode.new(invoice).instance_variable_get(:@code).payload.split("\n", -1)
  end
end
