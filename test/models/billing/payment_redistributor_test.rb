# frozen_string_literal: true

require "test_helper"

class Billing::PaymentsRedistributorTest < ActiveSupport::TestCase
  def redistribute!(member)
    Billing::PaymentsRedistributor.redistribute!(member.id)
  end

  test "splits payments amount on not canceled invoices" do
    travel_to "2024-01-01"
    invoice1 = create_membership_invoice(membership_amount_fraction: 3)
    invoice2 = create_membership_invoice(membership_amount_fraction: 2)
    invoice3 = create_membership_invoice(state: "canceled", membership_amount_fraction: 1)
    invoice3_bis = create_membership_invoice(membership_amount_fraction: 1)

    create_payment(invoice: invoice3, amount: 66.65)
    create_payment(amount: 70)

    redistribute!(members(:john))

    assert_equal 66.65, invoice1.reload.paid_amount
    assert_equal "closed", invoice1.state
    assert_equal 66.70, invoice2.reload.paid_amount
    assert_equal "closed", invoice2.state
    assert_equal 0, invoice3.reload.paid_amount
    assert_equal "canceled", invoice3.state
    assert_equal 3.30, invoice3_bis.reload.paid_amount
    assert_equal "open", invoice3_bis.state
  end

  test "handles payments with invoice_id first" do
    travel_to "2024-01-01"
    invoice1 = create_membership_invoice(membership_amount_fraction: 3)
    invoice2 = create_membership_invoice(membership_amount_fraction: 2)
    invoice3 = create_membership_invoice(membership_amount_fraction: 1)

    create_payment(invoice: invoice1, amount: 66.65)
    create_payment(invoice: invoice3, amount: 60)
    create_payment(invoice: invoice3, amount: 10)
    create_payment(amount: -3)

    redistribute!(members(:john))

    assert_equal 66.65, invoice1.reload.paid_amount
    assert_equal "closed", invoice1.state
    assert_equal 0.35, invoice2.reload.paid_amount
    assert_equal "open", invoice2.state
    assert_equal 66.65, invoice3.reload.paid_amount
    assert_equal "closed", invoice3.state
  end

  test "handles payments with invoice_id first, but remove money from the previously open invoice" do
    travel_to "2024-01-01"
    invoice1 = create_membership_invoice(membership_amount_fraction: 3)
    invoice2 = create_membership_invoice(membership_amount_fraction: 2)
    invoice3 = create_membership_invoice(membership_amount_fraction: 1)

    create_payment(invoice: invoice1, amount: 66.65)
    create_payment(invoice: invoice3, amount: 66.65)
    create_payment(invoice: invoice3, amount: 66.70)
    create_payment(amount: -3)

    redistribute!(members(:john))

    assert_equal 66.65, invoice1.reload.paid_amount
    assert_equal "closed", invoice1.state
    assert_equal 63.70, invoice2.reload.paid_amount
    assert_equal "open", invoice2.state
    assert_equal 66.65, invoice3.reload.paid_amount
    assert_equal "closed", invoice3.state
  end

  test "handles payback invoice with negative amount" do
    travel_to "2024-01-01"
    org(share_price: 30, shares_number: 1)

    invoice1 = create_membership_invoice(membership_amount_fraction: 3)
    invoice2 = create_invoice(shares_number: -2)
    invoice3 = create_membership_invoice(membership_amount_fraction: 2)

    create_payment(invoice: invoice1, amount: 66.65)

    redistribute!(members(:john))

    assert_equal 66.65, invoice1.reload.paid_amount
    assert_equal "closed", invoice1.state
    assert_equal 0, invoice2.reload.paid_amount
    assert_equal "closed", invoice2.state
    assert_equal 60.00, invoice3.reload.paid_amount
    assert_equal "open", invoice3.state
  end

  test "handles payback invoice with negative amount with direct negative payment" do
    travel_to "2024-01-01"
    org(share_price: 30, shares_number: 1)

    invoice1 = create_membership_invoice(membership_amount_fraction: 3)
    invoice2 = create_invoice(shares_number: -2)
    invoice3 = create_membership_invoice(membership_amount_fraction: 2)

    create_payment(invoice: invoice1, amount: 66.65)
    create_payment(invoice: invoice2, amount: -60)

    redistribute!(members(:john))

    assert_equal 66.65, invoice1.reload.paid_amount
    assert_equal "closed", invoice1.state
    assert_equal 0, invoice2.reload.paid_amount
    assert_equal "closed", invoice2.state
    assert_equal 0, invoice3.reload.paid_amount
    assert_equal "open", invoice3.state
  end

  test "does not take ignored payments into account" do
    travel_to "2024-01-01"
    org(share_price: 30, shares_number: 1)

    invoice1 = create_membership_invoice(membership_amount_fraction: 3)
    invoice2 = create_membership_invoice(membership_amount_fraction: 2)

    create_payment(invoice: invoice1, amount: 66.65)
    create_payment(invoice: invoice1, amount: 10, ignored_at: Time.current)

    redistribute!(members(:john))

    assert_equal 66.65, invoice1.reload.paid_amount
    assert_equal "closed", invoice1.state
    assert_equal 0, invoice2.reload.paid_amount
    assert_equal "open", invoice2.state

    assert_equal(-66.7, members(:john).reload.balance_amount)
  end

  test "nets targeted return payment against its own invoice without reopening older closed invoices" do
    travel_to "2024-01-01"
    member = members(:john)
    older_invoice = create_other_invoice(member: member, date: "2024-01-05", amount: 375)
    create_payment(member: member, amount: 375)

    returned_invoice = create_other_invoice(member: member, date: "2024-02-05", amount: 375)
    create_payment(invoice: returned_invoice, amount: 375)

    assert older_invoice.reload.closed?
    assert returned_invoice.reload.closed?

    create_payment(invoice: returned_invoice, amount: -375)

    assert older_invoice.reload.closed?
    assert_equal 375, older_invoice.paid_amount
    assert_nil older_invoice.reopened_at

    assert returned_invoice.reload.open?
    assert_equal 0, returned_invoice.paid_amount
    assert_equal 375, returned_invoice.missing_amount
    assert returned_invoice.reopened_at?
  end

  test "nets targeted return payment with fee against its own invoice so older closed invoices stay closed" do
    travel_to "2024-01-01"
    member = members(:john)
    older1 = create_other_invoice(member: member, date: "2024-01-05", amount: 62.50)
    older2 = create_other_invoice(member: member, date: "2024-02-05", amount: 62.50)
    create_payment(member: member, amount: 62.50)
    create_payment(member: member, amount: 62.50)

    returned_invoice = create_other_invoice(member: member, date: "2024-03-05", amount: 62.50)
    create_payment(invoice: returned_invoice, amount: 62.50)

    assert older1.reload.closed?
    assert older2.reload.closed?
    assert returned_invoice.reload.closed?

    create_payment(invoice: returned_invoice, amount: -66.97)

    assert older1.reload.closed?
    assert_equal 62.50, older1.paid_amount
    assert_nil older1.reopened_at

    assert older2.reload.closed?
    assert_equal 62.50, older2.paid_amount
    assert_nil older2.reopened_at

    assert returned_invoice.reload.open?
    assert_equal BigDecimal("-4.47"), returned_invoice.paid_amount
    assert_equal BigDecimal("66.97"), returned_invoice.missing_amount
    assert returned_invoice.reopened_at?
    assert_equal BigDecimal("-66.97"), Member.find(member.id).balance_amount

    # Subsequent repayment covering the invoice + return fee closes it again.
    create_payment(invoice: returned_invoice, amount: 66.97)
    assert returned_invoice.reload.closed?
    assert_equal BigDecimal("62.50"), returned_invoice.paid_amount
    assert_equal 0, Member.find(member.id).balance_amount
  end
end
