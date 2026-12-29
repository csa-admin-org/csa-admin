# frozen_string_literal: true

require "test_helper"

class Scheduled::BillingSEPADirectDebitOrdersUploaderJobTest < ActiveJob::TestCase
  setup do
    BankConnection.delete_all
  end

  test "enqueues SEPA direct debit order uploader job only for qualifying invoices" do
    german_org(sepa_creditor_identifier: "DE98ZZZ09999999999")
    create_mock_bank_connection

    assert Current.org.sepa_creditor_identifier?
    assert Current.org.bank_connection?

    member = members(:anna)
    member.update!(language: "de", country_code: "DE")
    member.sepa_mandates.create!(
      iban: "DE21500500009876543210",
      umr: "123456",
      signed_on: Date.parse("2023-12-24"),
      source: "admin")
    member.reload

    create_annual_fee_invoice(member: members(:john))

    closed_sepa_invoice = create_annual_fee_invoice(member: member)
    closed_sepa_invoice.update!(state: "closed")

    create_annual_fee_invoice(member: member)

    recent_sent_sepa_invoice = create_annual_fee_invoice(member: member)
    recent_sent_sepa_invoice.update!(sent_at: 1.day.ago)

    uploaded_sepa_invoice = create_annual_fee_invoice(member: member)
    uploaded_sepa_invoice.update!(sent_at: 5.days.ago, sepa_direct_debit_order_uploaded_at: 1.day.ago)

    qualifying_invoice = create_annual_fee_invoice(member: member)
    qualifying_invoice.update!(sent_at: 3.days.ago)

    assert_enqueued_jobs 1, only: Billing::SEPADirectDebitOrderUploaderJob do
      perform_enqueued_jobs only: Scheduled::BillingSEPADirectDebitOrdersUploaderJob do
        Scheduled::BillingSEPADirectDebitOrdersUploaderJob.perform_later
      end
    end

    assert_changes -> { qualifying_invoice.reload.sepa_direct_debit_order_uploaded? } do
      perform_enqueued_jobs
    end
    assert_equal "N042", qualifying_invoice.sepa_direct_debit_order_id
  end

  test "does not enqueue submitting or uncertain SEPA direct debit orders" do
    german_org(sepa_creditor_identifier: "DE98ZZZ09999999999")
    create_mock_bank_connection
    member = members(:anna)
    member.update!(language: "de", country_code: "DE")
    member.sepa_mandates.create!(
      iban: "DE21500500009876543210",
      umr: "123456",
      signed_on: Date.parse("2023-12-24"),
      source: "admin")
    member.reload

    submitting_invoice = create_annual_fee_invoice(member: member)
    submitting_invoice.update_columns(
      sent_at: 3.days.ago,
      sepa_direct_debit_submission_state: "submitting")

    uncertain_invoice = create_annual_fee_invoice(member: member)
    uncertain_invoice.update_columns(
      sent_at: 3.days.ago,
      sepa_direct_debit_submission_state: "uncertain")

    uploadable_invoice = create_annual_fee_invoice(member: member)
    uploadable_invoice.update!(sent_at: 3.days.ago)

    assert_enqueued_jobs 1, only: Billing::SEPADirectDebitOrderUploaderJob do
      perform_enqueued_jobs only: Scheduled::BillingSEPADirectDebitOrdersUploaderJob do
    Scheduled::BillingSEPADirectDebitOrdersUploaderJob.perform_later
      end
    end
  end

  test "does not report stuck on first enqueue even with an old sent_at and stamps enqueued_at" do
    german_org(sepa_creditor_identifier: "DE98ZZZ09999999999")
    create_mock_bank_connection
    member = members(:anna)
    member.update!(language: "de", country_code: "DE")
    member.sepa_mandates.create!(
      iban: "DE21500500009876543210",
      umr: "123456",
      signed_on: Date.parse("2023-12-24"),
      source: "admin")
    member.reload
    invoice = create_annual_fee_invoice(member: member)
    invoice.update!(sent_at: 30.days.ago)
    error = ErrorRecorder.new

    with_rails_error(error) do
      assert_enqueued_jobs 1, only: Billing::SEPADirectDebitOrderUploaderJob do
        perform_enqueued_jobs only: Scheduled::BillingSEPADirectDebitOrdersUploaderJob do
          Scheduled::BillingSEPADirectDebitOrdersUploaderJob.perform_later
        end
      end
    end

    assert_empty error.unexpected_errors
    assert invoice.reload.sepa_direct_debit_order_upload_enqueued_at?
  end

  test "reports uploadable SEPA invoices stuck past the grace window after first enqueue" do
    german_org(sepa_creditor_identifier: "DE98ZZZ09999999999")
    create_mock_bank_connection
    member = members(:anna)
    member.update!(language: "de", country_code: "DE")
    member.sepa_mandates.create!(
      iban: "DE21500500009876543210",
      umr: "123456",
      signed_on: Date.parse("2023-12-24"),
      source: "admin")
    member.reload
    enqueued_at = 2.days.ago.change(usec: 0)
    invoice = create_annual_fee_invoice(member: member)
    invoice.update!(sent_at: 5.days.ago, sepa_direct_debit_order_upload_enqueued_at: enqueued_at)
    error = ErrorRecorder.new

    with_rails_error(error) do
      perform_enqueued_jobs only: Scheduled::BillingSEPADirectDebitOrdersUploaderJob do
        Scheduled::BillingSEPADirectDebitOrdersUploaderJob.perform_later
      end
    end

    message, context = error.unexpected_errors.first
    assert_equal "SEPA direct debit orders stuck before upload", message
    assert_equal 1, context.fetch("invoices_count")
    assert_equal [ invoice.id ], context.fetch("invoice_ids")
    assert context.fetch("oldest_sent_at")
    assert context.fetch("oldest_enqueued_at")
    assert_equal enqueued_at, invoice.reload.sepa_direct_debit_order_upload_enqueued_at
  end

  test "does not auto-redebit or alert after a camt return with fee on a targeted invoice" do
    german_org(sepa_creditor_identifier: "DE98ZZZ09999999999")
    create_mock_bank_connection
    member = members(:anna)
    member.update!(language: "de", country_code: "DE")
    member.sepa_mandates.create!(
      iban: "DE21500500009876543210",
      umr: "123456",
      signed_on: Date.parse("2023-12-24"),
      source: "admin")
    member.reload

    older1 = create_other_invoice(member: member, date: 60.days.ago.to_date, amount: 62.50)
    older1.update!(sent_at: 60.days.ago)
    older2 = create_other_invoice(member: member, date: 30.days.ago.to_date, amount: 62.50)
    older2.update!(sent_at: 30.days.ago)
    create_payment(member: member, amount: 62.50)
    create_payment(member: member, amount: 62.50)

    returned_invoice = create_other_invoice(member: member, date: 10.days.ago.to_date, amount: 62.50)
    returned_invoice.update!(
      sent_at: 10.days.ago,
      sepa_direct_debit_order_id: "N00S",
      sepa_direct_debit_order_uploaded_at: 5.days.ago,
      sepa_direct_debit_submission_state: "submitted")
    create_payment(invoice: returned_invoice, amount: 62.50, origin: "camt.053")

    assert older1.reload.closed?
    assert older2.reload.closed?
    assert returned_invoice.reload.closed?

    return_data = Billing::CamtFile::PaymentData.new(
      origin: "camt.053",
      member_id: member.id,
      invoice_id: returned_invoice.id,
      amount: BigDecimal("-66.97"),
      date: Date.current,
      fingerprint: "camt-return-#{SecureRandom.hex(4)}")
    Billing::PaymentsProcessor.new([ return_data ]).process!

    assert older1.reload.closed?
    assert older2.reload.closed?
    assert returned_invoice.reload.open?
    assert returned_invoice.reopened?
    assert_equal BigDecimal("-4.47"), returned_invoice.paid_amount
    assert_equal BigDecimal("66.97"), returned_invoice.missing_amount

    error = ErrorRecorder.new
    with_rails_error(error) do
      assert_no_enqueued_jobs only: Billing::SEPADirectDebitOrderUploaderJob do
        perform_enqueued_jobs only: Scheduled::BillingSEPADirectDebitOrdersUploaderJob do
          Scheduled::BillingSEPADirectDebitOrdersUploaderJob.perform_later
        end
      end
    end

    assert_empty error.unexpected_errors
    assert_nil older1.reload.sepa_direct_debit_order_id
    assert_nil older2.reload.sepa_direct_debit_order_id
  end

  test "skips reopened invoices without a prior SEPA order ID" do
    german_org(sepa_creditor_identifier: "DE98ZZZ09999999999")
    create_mock_bank_connection
    member = members(:anna)
    member.update!(language: "de", country_code: "DE")
    member.sepa_mandates.create!(
      iban: "DE21500500009876543210",
      umr: "123456",
      signed_on: Date.parse("2023-12-24"),
      source: "admin")
    member.reload

    invoice = create_other_invoice(member: member, date: 30.days.ago.to_date, amount: 62.50)
    invoice.update!(sent_at: 30.days.ago)
    create_payment(member: member, amount: 62.50)
    assert invoice.reload.closed?

    # An untargeted reversal reopens the previously closed invoice.
    create_payment(member: member, amount: -10.00)
    assert invoice.reload.open?
    assert invoice.reopened?
    assert_nil invoice.sepa_direct_debit_order_id

    error = ErrorRecorder.new
    with_rails_error(error) do
      assert_no_enqueued_jobs only: Billing::SEPADirectDebitOrderUploaderJob do
        perform_enqueued_jobs only: Scheduled::BillingSEPADirectDebitOrdersUploaderJob do
          Scheduled::BillingSEPADirectDebitOrdersUploaderJob.perform_later
        end
      end
    end

    assert_empty error.unexpected_errors
    assert_nil invoice.reload.sepa_direct_debit_order_upload_enqueued_at
  end

  test "does nothing if org has no sepa_creditor_identifier" do
    german_org(sepa_creditor_identifier: nil)
    create_mock_bank_connection
    assert_not Current.org.sepa_creditor_identifier?
    assert Current.org.bank_connection?

    member = members(:anna)
    member.update!(language: "de", country_code: "DE")
    member.sepa_mandates.create!(
      iban: "DE21500500009876543210",
      umr: "123456",
      signed_on: Date.parse("2023-12-24"),
      source: "admin")
    member.reload

    qualifying_invoice = create_annual_fee_invoice(member: member)
    qualifying_invoice.update!(sent_at: 5.days.ago)

    assert_no_enqueued_jobs only: Billing::SEPADirectDebitOrderUploaderJob do
      perform_enqueued_jobs only: Scheduled::BillingSEPADirectDebitOrdersUploaderJob do
        Scheduled::BillingSEPADirectDebitOrdersUploaderJob.perform_later
      end
    end
  end

  test "does nothing if org has no bank_connection" do
    german_org(sepa_creditor_identifier: "DE98ZZZ09999999999")
    assert Current.org.sepa_creditor_identifier?
    assert_not Current.org.bank_connection?

    member = members(:anna)
    member.update!(language: "de", country_code: "DE")
    member.sepa_mandates.create!(
      iban: "DE21500500009876543210",
      umr: "123456",
      signed_on: Date.parse("2023-12-24"),
      source: "admin")
    member.reload

    qualifying_invoice = create_annual_fee_invoice(member: member)
    qualifying_invoice.update!(sent_at: 5.days.ago)

    assert_no_enqueued_jobs only: Billing::SEPADirectDebitOrderUploaderJob do
      perform_enqueued_jobs only: Scheduled::BillingSEPADirectDebitOrdersUploaderJob do
        Scheduled::BillingSEPADirectDebitOrdersUploaderJob.perform_later
      end
    end
  end

  test "does nothing if bank connection cannot upload SEPA direct debits" do
    german_org(sepa_creditor_identifier: "DE98ZZZ09999999999")
    create_bunq_bank_connection
    assert Current.org.sepa_creditor_identifier?
    assert Current.org.bank_connection?
    assert_not Current.org.bank_connection_sepa_direct_debit_upload?

    member = members(:anna)
    member.update!(language: "de", country_code: "DE")
    member.sepa_mandates.create!(
      iban: "DE21500500009876543210",
      umr: "123456",
      signed_on: Date.parse("2023-12-24"),
      source: "admin")
    member.reload

    qualifying_invoice = create_annual_fee_invoice(member: member)
    qualifying_invoice.update!(sent_at: 5.days.ago)

    assert_no_enqueued_jobs only: Billing::SEPADirectDebitOrderUploaderJob do
      perform_enqueued_jobs only: Scheduled::BillingSEPADirectDebitOrdersUploaderJob do
        Scheduled::BillingSEPADirectDebitOrdersUploaderJob.perform_later
      end
    end
  end

  private

  def create_mock_bank_connection
    BankConnection.create!(
      provider: "mock",
      active: true,
      state: "ready",
      credentials: { password: "secret" })
  end

  def create_bunq_bank_connection
    BankConnection.create!(
      provider: "bunq",
      active: true,
      state: "ready",
      credentials: { api_key: "secret" })
  end
end
