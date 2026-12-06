# frozen_string_literal: true

require "test_helper"
require "minitest/mock"

class Billing::PaymentsProcessorTest < ActiveSupport::TestCase
  include ActionMailer::TestHelper

  PaymentData = Billing::CamtFile::PaymentData

  setup do
    BankConnection.delete_all
  end

  test "retrieve and process delegates to connection process hook" do
    connection = ProcessPaymentsConnection.new
    organization = Struct.new(:active_bank_connection).new(connection)

    Current.reset
    Organization.stub(:instance, organization) do
      assert Billing::PaymentsProcessor.retrieve_and_process!
    end

    assert connection.processed
  ensure
    Current.reset
  end

  test "retrieve and process marks table-backed bunq imports as succeeded" do
    invoice = invoices(:annual_fee)
    payment_data = PaymentData.new(
      origin: "bunq",
      member_id: invoice.member_id,
      invoice_id: invoice.id,
      amount: 30,
      date: Date.current,
      fingerprint: "bunq-test-#{SecureRandom.hex(4)}")
    connection = BankConnection.create!(
      provider: "bunq",
      active: true,
      state: "ready",
      credentials: bunq_credentials)

    connection.stub(:adapter, PaymentsDataConnection.new([ payment_data ])) do
      Current.org.stub(:active_bank_connection, connection) do
        assert Billing::PaymentsProcessor.retrieve_and_process!
      end
    end

    connection.reload
    assert_equal "healthy", connection.health_status
    assert connection.last_import_attempted_at?
    assert connection.last_import_succeeded_at?
    assert_nil connection.last_no_data_at
    assert_nil connection.last_error_class
    assert_equal 1, connection.status_details.dig("last_import", "payments_count")
    assert_equal "bunq", connection.status_details.dig("last_import", "operation", "provider")
  end

  test "retrieve and process does nothing without an active bank connection" do
    assert_empty BankConnection.all
    assert_nil Billing::PaymentsProcessor.retrieve_and_process!
  end

  test "retrieve and process marks table-backed provider errors" do
    error = ErrorRecorder.new
    connection = BankConnection.create!(
      provider: "bunq",
      name: "bunq",
      active: true,
      state: "ready",
      credentials: bunq_credentials)

    with_rails_error(error) do
      connection.stub(:adapter, FailingPaymentsDataConnection.new(Billing::Bunq::AuthenticationError.new("authentication failed"))) do
        Current.org.stub(:active_bank_connection, connection) do
          assert_raises(Billing::Bunq::AuthenticationError) do
            Billing::PaymentsProcessor.retrieve_and_process!
          end
        end
      end
    end

    connection.reload
    assert_equal "errored", connection.health_status
    assert connection.last_import_attempted_at?
    assert_equal "Billing::Bunq::AuthenticationError", connection.last_error_class
    assert_equal "payment_import", connection.status_details.dig("last_error", "operation_kind")
    assert_empty error.reports
    refute_includes connection.status_details.to_json, bunq_credentials.fetch(:api_key)
    refute_includes connection.status_details.to_json, bunq_credentials.fetch(:private_key)
  end

  test "creates payment for valid member and invoice" do
    invoice = invoices(:annual_fee)
    member = invoice.member
    data = PaymentData.new(
      origin: "camt.054",
      member_id: member.id,
      invoice_id: invoice.id,
      amount: 30,
      date: Date.current)

    assert_difference "Payment.count", 1 do
      Billing::PaymentsProcessor.new([ data ]).process!
    end

    payment = Payment.last
    assert_equal invoice, payment.invoice
    assert_equal 30, payment.amount
    assert_equal "camt.054", payment.origin
  end

  test "skips payment when member_id is missing" do
    invoice = invoices(:annual_fee)
    data = PaymentData.new(
      origin: "camt.054",
      member_id: nil,
      invoice_id: invoice.id,
      amount: 30,
      date: Date.current)

    assert_no_difference "Payment.count" do
      Billing::PaymentsProcessor.new([ data ]).process!
    end
  end

  test "skips payment when member does not exist" do
    invoice = invoices(:annual_fee)
    data = PaymentData.new(
      origin: "camt.054",
      member_id: 999999,
      invoice_id: invoice.id,
      amount: 30,
      date: Date.current)

    assert_no_difference "Payment.count" do
      Billing::PaymentsProcessor.new([ data ]).process!
    end
  end

  test "skips payment when invoice does not exist" do
    member = members(:john)
    data = PaymentData.new(
      origin: "camt.054",
      member_id: member.id,
      invoice_id: 999999,
      amount: 30,
      date: Date.current)

    assert_no_difference "Payment.count" do
      Billing::PaymentsProcessor.new([ data ]).process!
    end
  end

  test "skips payment when invoice does not belong to member" do
    member = members(:john)
    invoice = invoices(:annual_fee) # belongs to martha, not john
    data = PaymentData.new(
      origin: "camt.054",
      member_id: member.id,
      invoice_id: invoice.id,
      amount: 30,
      date: Date.current)

    assert_no_difference "Payment.count" do
      Billing::PaymentsProcessor.new([ data ]).process!
    end
  end

  test "does not create duplicate payment with same fingerprint on replay" do
    invoice = invoices(:annual_fee)
    member = invoice.member
    data = PaymentData.new(
      origin: "camt.054",
      member_id: member.id,
      invoice_id: invoice.id,
      amount: 30,
      date: Date.current,
      fingerprint: "unique123")

    assert_difference "Payment.count", 1 do
      Billing::PaymentsProcessor.new([ data ]).process!
    end

    assert_no_difference "Payment.count" do
      Billing::PaymentsProcessor.new([ data ]).process!
    end
  end

  test "reconciles one legacy CAMT payment across statement and notification origins" do
    invoice = invoices(:annual_fee)
    payment = Payment.create!(
      invoice: invoice,
      amount: 30,
      date: Date.current,
      origin: "camt.053")
    data = PaymentData.new(
      origin: "camt.054",
      member_id: invoice.member_id,
      invoice_id: invoice.id,
      amount: 30,
      date: Date.current,
      fingerprint: "camt-cutover")

    assert_no_difference "Payment.count" do
      Billing::PaymentsProcessor.new([ data ], raise_on_error: true).process!
    end

    assert_equal "camt-cutover", payment.reload.fingerprint
    assert_equal "camt.054", payment.origin
  end

  test "reports ambiguous legacy CAMT reconciliation without creating a payment" do
    invoice = invoices(:annual_fee)
    2.times do
      Payment.create!(
        invoice: invoice,
        amount: 30,
        date: Date.current,
        origin: "camt.054")
    end
    data = PaymentData.new(
      origin: "camt.054",
      member_id: invoice.member_id,
      invoice_id: invoice.id,
      amount: 30,
      date: Date.current,
      fingerprint: "camt-ambiguous")
    event = EventRecorder.new

    with_rails_event(event) do
      assert_no_difference "Payment.count" do
        Billing::PaymentsProcessor.new([ data ], raise_on_error: true).process!
      end
    end

    name, payload = event.notifications.sole
    assert_equal :payment_processing_legacy_camt_fingerprint_ambiguous, name
    assert_equal 2, payload.fetch(:payments_count)
    assert_equal [ nil, nil ], Payment.where(
      origin: "camt.054",
      invoice_id: invoice.id,
      amount: 30,
      date: Date.current,
      fingerprint: nil).pluck(:fingerprint)
  end

  test "claims an imported payment that used the shared entry reference" do
    invoice = invoices(:annual_fee)
    payment = Payment.create!(
      invoice: invoice,
      amount: 30,
      date: Date.current,
      origin: "camt.053",
      fingerprint: "legacy-entry-reference")
    data = PaymentData.new(
      origin: "camt.053",
      member_id: invoice.member_id,
      invoice_id: invoice.id,
      amount: 30,
      date: Date.current,
      fingerprint: "entry-reference",
      legacy_fingerprint: "legacy-entry-reference")

    assert_no_difference "Payment.count" do
      Billing::PaymentsProcessor.new([ data ], raise_on_error: true).process!
    end

    assert_equal "entry-reference", payment.reload.fingerprint
  end

  test "does not claim a shared entry reference for a different credit" do
    invoice = invoices(:annual_fee)
    payment = Payment.create!(
      invoice: invoice,
      amount: 30,
      date: Date.current,
      origin: "camt.053",
      fingerprint: "legacy-entry-reference")
    data = PaymentData.new(
      origin: "camt.053",
      member_id: invoice.member_id,
      invoice_id: invoice.id,
      amount: 10,
      date: Date.current,
      fingerprint: "other-entry-reference",
      legacy_fingerprint: "legacy-entry-reference")

    assert_difference "Payment.count", 1 do
      Billing::PaymentsProcessor.new([ data ], raise_on_error: true).process!
    end

    assert_equal "legacy-entry-reference", payment.reload.fingerprint
    assert Payment.exists?(fingerprint: "other-entry-reference", amount: 10)
  end

  test "continues processing after a payment fingerprint race" do
    invoice = invoices(:annual_fee)
    first_payment = PaymentData.new(
      origin: "camt.054",
      member_id: invoice.member_id,
      invoice_id: invoice.id,
      amount: 1,
      date: Date.current,
      fingerprint: "race-#{SecureRandom.hex(4)}")
    second_payment = PaymentData.new(
      origin: "camt.054",
      member_id: invoice.member_id,
      invoice_id: invoice.id,
      amount: 2,
      date: Date.current,
      fingerprint: "next-#{SecureRandom.hex(4)}")
    raced = false

    assert_difference "Payment.count", 2 do
      Payment.stub(:find_or_initialize_by, lambda { |attrs|
    unless raced
      raced = true
      Payment.create!(attrs.merge(origin: first_payment.origin))
    end
    Payment.new(attrs)
      }) do
    assert Billing::PaymentsProcessor.new(
      [ first_payment, second_payment ],
      raise_on_error: true).process!
      end
    end

    assert Payment.exists?(fingerprint: first_payment.fingerprint)
    assert Payment.exists?(fingerprint: second_payment.fingerprint)
  end

  test "raises processing errors when requested" do
    invoice = invoices(:annual_fee)
    member = invoice.member
    data = PaymentData.new(
      origin: "camt.054",
      member_id: member.id,
      invoice_id: invoice.id,
      amount: 0,
      date: Date.current)

    assert_raises(ActiveRecord::RecordInvalid) do
      Billing::PaymentsProcessor.new([ data ], raise_on_error: true).process!
    end
  end

  test "returns early when payments data is empty" do
    assert_no_difference "Payment.count" do
      result = Billing::PaymentsProcessor.new([]).process!
      assert result
    end
  end

  test "notifies payment_origin_override when persisted payment origin changes" do
    invoice = invoices(:annual_fee)
    payment = Payment.create!(
      invoice: invoice,
      amount: 30,
      date: Date.current,
      origin: "camt.053",
      fingerprint: "origin-override-fp")
    data = PaymentData.new(
      origin: "camt.054",
      member_id: invoice.member_id,
      invoice_id: invoice.id,
      amount: 30,
      date: Date.current,
      fingerprint: "origin-override-fp")
    event = EventRecorder.new

    with_rails_event(event) do
      assert_no_difference "Payment.count" do
        Billing::PaymentsProcessor.new([ data ]).process!
      end
    end

    assert_equal "camt.054", payment.reload.origin
    name, payload = event.notifications.sole
    assert_equal :payment_origin_override, name
    assert_equal payment.id, payload.fetch(:payment_id)
    assert_equal "camt.053", payload.fetch(:previous_origin)
    assert_equal "camt.054", payload.fetch(:origin)
  end

  test "ensure_recent_payments! reports unexpected error when recent sent invoice has no recent imported payments" do
    Payment.import.update_all(created_at: 7.weeks.ago)
    last_payment = Payment.import.reorder(:created_at).last
    Invoice.not_canceled.sent.update_all(created_at: 7.weeks.ago)
    invoices(:annual_fee).update_columns(sent_at: 1.day.ago, created_at: 1.day.ago)

    data = PaymentData.new(
      origin: "camt.054",
      member_id: nil,
      invoice_id: invoices(:annual_fee).id,
      amount: 30,
      date: Date.current)
    error = ErrorRecorder.new

    with_rails_error(error) do
      Billing::PaymentsProcessor.new([ data ]).process!
    end

    assert_equal 1, error.unexpected_errors.size
    message, context = error.unexpected_errors.first
    assert_equal "No recent payment error", message
    assert_equal last_payment.id, context.fetch(:last_payment_id)
    assert_equal last_payment.date, context.fetch(:last_payment_date)
    assert_equal last_payment.created_at, context.fetch(:last_payment_created_at)
  end

  test "ensure_recent_payments! skips alert when a recent imported payment exists" do
    Payment.import.update_all(created_at: 7.weeks.ago)
    Invoice.not_canceled.sent.update_all(created_at: 7.weeks.ago)
    invoice = invoices(:annual_fee)
    invoice.update_columns(sent_at: 1.day.ago, created_at: 1.day.ago)

    data = PaymentData.new(
      origin: "camt.054",
      member_id: invoice.member_id,
      invoice_id: invoice.id,
      amount: 30,
      date: Date.current,
      fingerprint: "recent-import-fp")
    error = ErrorRecorder.new

    with_rails_error(error) do
      Billing::PaymentsProcessor.new([ data ]).process!
    end

    assert_empty error.unexpected_errors
  end

  test "ensure_recent_payments! skips alert when no recent sent invoice exists" do
    Payment.import.update_all(created_at: 7.weeks.ago)
    Invoice.not_canceled.sent.update_all(created_at: 7.weeks.ago)

    data = PaymentData.new(
      origin: "camt.054",
      member_id: nil,
      invoice_id: invoices(:annual_fee).id,
      amount: 30,
      date: Date.current)
    error = ErrorRecorder.new

    with_rails_error(error) do
      Billing::PaymentsProcessor.new([ data ]).process!
    end

    assert_empty error.unexpected_errors
  end

  test "ensure_recent_payments! skips alert when no historical imported payment exists" do
    Payment.import.delete_all
    Invoice.not_canceled.sent.update_all(created_at: 7.weeks.ago)
    invoices(:annual_fee).update_columns(sent_at: 1.day.ago, created_at: 1.day.ago)

    data = PaymentData.new(
      origin: "camt.054",
      member_id: nil,
      invoice_id: invoices(:annual_fee).id,
      amount: 30,
      date: Date.current)
    error = ErrorRecorder.new

    with_rails_error(error) do
      Billing::PaymentsProcessor.new([ data ]).process!
    end

    assert_empty error.unexpected_errors
  end

  test "notifies admins on overpaid invoice and reversal payment" do
    admins(:ultra).update!(notifications: %w[invoice_overpaid payment_reversal])
    invoice = invoices(:annual_fee)

    overpayment = PaymentData.new(
      origin: "camt.054",
      member_id: invoice.member_id,
      invoice_id: invoice.id,
      amount: 50,
      date: Date.current,
      fingerprint: "overpay-fp")
    reversal = PaymentData.new(
      origin: "camt.054",
      member_id: invoice.member_id,
      invoice_id: invoice.id,
      amount: -10,
      date: Date.current,
      fingerprint: "reversal-fp")

    assert_difference "AdminMailer.deliveries.size", 2 do
      perform_enqueued_jobs do
        Billing::PaymentsProcessor.new([ overpayment, reversal ]).process!
      end
    end

    subjects = AdminMailer.deliveries.last(2).map(&:subject)
    assert_includes subjects, "Overpaid invoice ##{invoice.id}"
    assert_includes subjects, "Payment reversal for invoice ##{invoice.id}"
  end

  test "reports errors and continues processing when raise_on_error is false" do
    invoice = invoices(:annual_fee)
    invalid = PaymentData.new(
      origin: "camt.054",
      member_id: invoice.member_id,
      invoice_id: invoice.id,
      amount: 0,
      date: Date.current)
    valid = PaymentData.new(
      origin: "camt.054",
      member_id: invoice.member_id,
      invoice_id: invoice.id,
      amount: 15,
      date: Date.current,
      fingerprint: "continue-after-error")
    error = ErrorRecorder.new

    with_rails_error(error) do
      assert_difference "Payment.count", 1 do
        assert Billing::PaymentsProcessor.new([ invalid, valid ]).process!
      end
    end

    assert_equal 1, error.reports.size
    assert_instance_of ActiveRecord::RecordInvalid, error.reports.first.first
    assert Payment.exists?(fingerprint: "continue-after-error")
  end

  def with_rails_event(event)
    original = Rails.method(:event)
    Rails.define_singleton_method(:event) { event }
    yield
  ensure
    Rails.define_singleton_method(:event, original)
  end

  def bunq_credentials
    {
      private_key: cached_rsa_key(2048, :bunq).to_pem,
      installation_token: "test_installation_token",
      api_key: "test_api_key",
      user_id: 12345,
      monetary_account_id: 67890
    }
  end

  class EventRecorder
    attr_reader :notifications

    def initialize
      @notifications = []
    end

    def notify(name, **payload)
      notifications << [ name, payload ]
    end
  end

  class ProcessPaymentsConnection
    attr_reader :processed

    def runtime_adapter
      self
    end

    def process_payments!
      @processed = true
    end
  end

  class PaymentsDataConnection
    def initialize(payments_data)
      @payments_data = payments_data
    end

    def payments_data
      @payments_data
    end
  end

  class FailingPaymentsDataConnection
    def initialize(error)
      @error = error
    end

    def payments_data
      raise @error
    end
  end
end
