# frozen_string_literal: true

require "test_helper"

class Billing::SEPADirectDebitOrderUploaderJobTest < ActiveJob::TestCase
  setup do
    BankConnection.delete_all
    german_org(sepa_creditor_identifier: "DE98ZZZ09999999999")
    create_mock_bank_connection
    @member = members(:anna)
    @member.update!(language: "de", country_code: "DE")
    @member.sepa_mandates.create!(
      iban: "DE21500500009876543210",
      umr: "123456",
      signed_on: Date.parse("2023-12-24"),
      source: "admin")
    @member.reload
  end

  test "uploads SEPA direct debit order when uploadable and due" do
    invoice = create_annual_fee_invoice(member: @member)
    invoice.update!(sent_at: 3.days.ago)

    assert_changes -> { invoice.reload.sepa_direct_debit_order_uploaded? }, from: false, to: true do
      perform_enqueued_jobs only: Billing::SEPADirectDebitOrderUploaderJob do
        Billing::SEPADirectDebitOrderUploaderJob.perform_later(invoice)
      end
    end

    assert_equal "N042", invoice.sepa_direct_debit_order_id
    assert_equal "submitted", invoice.sepa_direct_debit_submission_state
  end

  test "no-op when invoice is no longer uploadable" do
    invoice = create_annual_fee_invoice(member: @member)
    invoice.update!(sent_at: 3.days.ago, state: "closed")

    assert_no_changes -> { invoice.reload.sepa_direct_debit_order_uploaded_at } do
      perform_enqueued_jobs only: Billing::SEPADirectDebitOrderUploaderJob do
        Billing::SEPADirectDebitOrderUploaderJob.perform_later(invoice)
      end
    end
    assert_nil invoice.sepa_direct_debit_order_id
  end

  test "no-op when invoice is already uploaded" do
    uploaded_at = 1.day.ago.change(usec: 0)
    invoice = create_annual_fee_invoice(member: @member)
    invoice.update!(
      sent_at: 5.days.ago,
      sepa_direct_debit_order_id: "N001",
      sepa_direct_debit_order_uploaded_at: uploaded_at,
      sepa_direct_debit_submission_state: "submitted")

    perform_enqueued_jobs only: Billing::SEPADirectDebitOrderUploaderJob do
      Billing::SEPADirectDebitOrderUploaderJob.perform_later(invoice)
    end

    invoice.reload
    assert_equal "N001", invoice.sepa_direct_debit_order_id
    assert_equal uploaded_at, invoice.sepa_direct_debit_order_uploaded_at
  end

  test "no-op when automatic upload is not yet due" do
    invoice = create_annual_fee_invoice(member: @member)
    invoice.update!(sent_at: 1.day.ago)

    assert_no_changes -> { invoice.reload.sepa_direct_debit_order_uploaded_at } do
      perform_enqueued_jobs only: Billing::SEPADirectDebitOrderUploaderJob do
        Billing::SEPADirectDebitOrderUploaderJob.perform_later(invoice)
      end
    end
    assert_nil invoice.sepa_direct_debit_order_id
  end

  test "no-op when bank connection cannot upload SEPA direct debits" do
    invoice = create_annual_fee_invoice(member: @member)
    invoice.update!(sent_at: 3.days.ago)
    BankConnection.delete_all

    assert_no_changes -> { invoice.reload.sepa_direct_debit_order_uploaded_at } do
      perform_enqueued_jobs only: Billing::SEPADirectDebitOrderUploaderJob do
        Billing::SEPADirectDebitOrderUploaderJob.perform_later(invoice)
      end
    end
    assert_nil invoice.sepa_direct_debit_order_id
  end

  test "no-op when invoice was reopened" do
    invoice = create_annual_fee_invoice(member: @member)
    invoice.update!(sent_at: 5.days.ago, reopened_at: Time.current)

    assert_no_changes -> { invoice.reload.sepa_direct_debit_order_uploaded_at } do
      perform_enqueued_jobs only: Billing::SEPADirectDebitOrderUploaderJob do
        Billing::SEPADirectDebitOrderUploaderJob.perform_later(invoice)
      end
    end
    assert_nil invoice.sepa_direct_debit_order_id
  end

  test "no-op when invoice has no positive missing_amount" do
    invoice = create_annual_fee_invoice(member: @member)
    invoice.update_columns(sent_at: 5.days.ago, paid_amount: invoice.amount)

    assert_no_changes -> { invoice.reload.sepa_direct_debit_order_uploaded_at } do
      perform_enqueued_jobs only: Billing::SEPADirectDebitOrderUploaderJob do
        Billing::SEPADirectDebitOrderUploaderJob.perform_later(invoice)
      end
    end
    assert_nil invoice.sepa_direct_debit_order_id
  end

  private

  def create_mock_bank_connection
    BankConnection.create!(
      provider: "mock",
      active: true,
      state: "ready",
      credentials: { password: "secret" })
  end
end
