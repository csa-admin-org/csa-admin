# frozen_string_literal: true

require "test_helper"

class InvoiceTest < ActiveSupport::TestCase
  test "set local currency code on initialize" do
    org(local_currency_code: "RAD", features: [ "local_currency" ])
    member = members(:john)
    member.update!(use_local_currency: true)

    invoice = create_annual_fee_invoice(member: member)
    assert_equal "RAD", invoice.currency_code
  end

  test "set local currency code for membership invoice" do
    org(local_currency_code: "RAD", features: [ "local_currency" ])
    member = members(:john)
    member.update!(use_local_currency: true)

    invoice = create_membership_invoice(member: member)
    assert_equal "RAD", invoice.currency_code
  end

  test "set local currency code for annual fee invoice when membership_annual_fee_only" do
    org(local_currency_code: "RAD", features: [ "local_currency" ], local_currency_membership_annual_fee_only: true)
    member = members(:john)
    member.update!(use_local_currency: true)

    invoice = create_annual_fee_invoice(member: member)
    assert_equal "RAD", invoice.currency_code
  end

  test "do not set local currency code for other entity types when membership_annual_fee_only" do
    org(local_currency_code: "RAD", features: [ "local_currency" ], local_currency_membership_annual_fee_only: true)
    member = members(:john)
    member.update!(use_local_currency: true)

    invoice = create_invoice(
      member: member,
      entity_type: "Other",
      items_attributes: {
        "0" => { description: "A custom item", amount: 100 }
      }
    )
    assert_equal "CHF", invoice.currency_code
  end

  test "set local currency code for other entity types when membership_annual_fee_only is false" do
    org(local_currency_code: "RAD", features: [ "local_currency" ], local_currency_membership_annual_fee_only: false)
    member = members(:john)
    member.update!(use_local_currency: true)

    invoice = create_invoice(
      member: member,
      entity_type: "Other",
      items_attributes: {
        "0" => { description: "A custom item", amount: 100 }
      }
    )
    assert_equal "RAD", invoice.currency_code
  end

  test "do not update currency code on update" do
    travel_to "2024-04-01"
    org(local_currency_code: "RAD", features: [ "local_currency" ])
    invoice = invoices(:annual_fee)
    invoice.member.update!(use_local_currency: true)

    assert_no_changes -> { invoice.reload.currency_code } do
      invoice.update!(sent_at: Time.current)
    end
  end

  test "ensure organization IBAN presence" do
    org(iban: nil)
    invoice = Invoice.new
    assert_not invoice.valid?
    assert_includes invoice.errors[:base], "Your IBAN number is not configured"
  end

  test "blank nested item reports item validation errors without masking nil amount" do
    invoice = Invoice.new(
      member: members(:john),
      date: Date.new(2024, 6, 1),
      items_attributes: {
        "0" => { description: "", amount: "" }
      })

    assert_not invoice.valid?
    assert_not invoice.save
    assert_equal "Other", invoice.entity_type
    item = invoice.items.sole
    assert_nil item.amount
    assert_includes item.errors[:description], "can't be blank"
    assert_includes item.errors[:amount], "can't be blank"
  end

  test "items_attributes sums present amounts when another item amount is blank" do
    invoice = Invoice.new(
      member: members(:john),
      date: Date.new(2024, 6, 1),
      items_attributes: {
        "0" => { description: "Tomatoes", amount: "12.5" },
        "1" => { description: "", amount: "" }
      })

    assert_equal 12.5, invoice.amount
    assert_not invoice.valid?
    assert_nil invoice.items.last.amount
  end

  test "blank nested attachment reports file validation error instead of raising" do
    invoice = Invoice.new(
      member: members(:john),
      date: Date.new(2024, 6, 1),
      items_attributes: {
        "0" => { description: "Tomatoes", amount: "12.5" }
      },
      attachments_attributes: {
        "0" => { file: "" }
      })

    assert_not invoice.valid?
    assert_includes invoice.attachments.sole.errors[:file], "can't be blank"
  end
end
