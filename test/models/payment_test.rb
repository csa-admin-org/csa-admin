# frozen_string_literal: true

require "test_helper"

class PaymentTest < ActiveSupport::TestCase
  test "ensure invoice currency matches" do
    travel_to "2024-04-01"
    org(
      features: [ "local_currency" ],
      local_currency_code: "RAD",
      local_currency_identifier: "test_shop",
      local_currency_wallet: "0x1234567890abcdef")

    invoice = invoices(:annual_fee)

    payment = Payment.new(
      invoice: invoice,
      amount: 42,
      date: Date.current)

    assert_equal invoice.currency_code, payment.currency_code
    assert payment.valid?

    payment.currency_code = "RAD"

    assert_not payment.valid?
    assert_includes payment.errors[:currency_code], "is invalid"
  end

  test "store created_by via audit" do
    payment = create_payment
    assert_equal System.instance, payment.created_by

    Current.session = sessions(:ultra)
    payment = create_payment
    assert_equal admins(:ultra), payment.created_by
  end

  test "store updated_by" do
    payment = create_payment
    assert_nil payment.updated_by

    payment.update(amount: 1)
    assert_equal System.instance, payment.updated_by

    Current.session = sessions(:ultra)
    payment.update(amount: 2)
    assert_equal admins(:ultra), payment.updated_by
  end

  test "#ignore / #unignore" do
    invoice = invoices(:annual_fee)

    payment = create_payment(
      origin: "camt.054",
      member: invoice.member,
      amount: invoice.amount)

    assert invoice.reload.closed?
    assert_equal 0, invoice.member.balance_amount

    payment.ignore!

    assert_not invoice.reload.closed?
    assert_equal(-30, invoice.member.balance_amount)

    payment.unignore!

    assert invoice.reload.closed?
    assert_equal 0, invoice.member.balance_amount
  end

  test "send reversal notification to admins" do
    invoice = invoices(:annual_fee)

    admin = admins(:ultra)
    admin.update!(notifications: %w[payment_reversal])

    payment = create_payment(
      invoice: invoice,
      member: invoice.member,
      amount: -1 * invoice.amount)

    assert_difference "AdminMailer.deliveries.size" do
      perform_enqueued_jobs { payment.send_reversal_notification_to_admins! }
    end

    mail = AdminMailer.deliveries.last
    assert_equal "Payment reversal for invoice ##{invoice.id}", mail.subject
    assert_equal [ admin.email ], mail.to
    assert_includes mail.body.encoded, "Hello Thibaud,"
    assert_includes mail.body.encoded, "Martha"
  end

  test "send_reversal_notification_to_admins! is idempotent and ignores non-reversal payments" do
    admins(:ultra).update!(notifications: %w[payment_reversal])
    invoice = invoices(:annual_fee)

    positive_payment = create_payment(
      invoice: invoice,
      member: invoice.member,
      amount: 10)

    assert_no_difference "AdminMailer.deliveries.size" do
      perform_enqueued_jobs { positive_payment.send_reversal_notification_to_admins! }
    end
    assert_nil positive_payment.reload.reversal_notification_sent_at

    reversal_payment = create_payment(
      invoice: invoice,
      member: invoice.member,
      amount: -10)

    assert_difference "AdminMailer.deliveries.size", 1 do
      perform_enqueued_jobs { reversal_payment.send_reversal_notification_to_admins! }
    end
    assert reversal_payment.reload.reversal_notification_sent_at?

    assert_no_difference "AdminMailer.deliveries.size" do
      perform_enqueued_jobs { reversal_payment.send_reversal_notification_to_admins! }
    end
  end

  test "validates amount presence and non-zero numericality" do
    payment = Payment.new(member: members(:john), date: Date.current, amount: 0)
    assert_not payment.valid?
    assert_not_empty payment.errors[:amount]

    payment.amount = nil
    assert_not payment.valid?
    assert_not_empty payment.errors[:amount]

    payment.amount = -15
    assert payment.valid?
  end

  test "invoice= and invoice_id= sync member and currency_code" do
    invoice = invoices(:annual_fee)

    payment_by_record = Payment.new(invoice: invoice, amount: 10, date: Date.current)
    assert_equal invoice.member, payment_by_record.member
    assert_equal invoice.currency_code, payment_by_record.currency_code

    payment_by_id = Payment.new(invoice_id: invoice.id, amount: 10, date: Date.current)
    assert_equal invoice, payment_by_id.invoice
    assert_equal invoice.member, payment_by_id.member
    assert_equal invoice.currency_code, payment_by_id.currency_code
  end

  test "can_destroy? and can_update? only allow manual payments" do
    manual_payment = create_payment(origin: "manual")
    import_payment = create_payment(origin: "camt.054")

    assert manual_payment.can_destroy?
    assert manual_payment.can_update?
    assert_equal "manual", manual_payment.type
    assert_equal "manual", manual_payment.state

    assert_not import_payment.can_destroy?
    assert_not import_payment.can_update?
    assert_equal "import", import_payment.type
    assert_equal "import", import_payment.state
  end

  test "can_ignore? and can_unignore? guard state transitions" do
    manual_payment = create_payment(origin: "manual")
    assert_not manual_payment.can_ignore?
    assert_not manual_payment.can_unignore?
    manual_payment.ignore!
    assert_not manual_payment.reload.ignored?

    import_payment = create_payment(origin: "camt.054")
    assert import_payment.can_ignore?
    assert_not import_payment.can_unignore?
    import_payment.unignore!
    assert_not import_payment.reload.ignored?

    import_payment.ignore!
    assert import_payment.reload.ignored?
    assert_equal "ignored", import_payment.state
    assert_not import_payment.can_ignore?
    assert import_payment.can_unignore?

    original_ignored_at = import_payment.ignored_at
    travel 1.minute do
      import_payment.ignore!
    end
    assert_equal original_ignored_at, import_payment.reload.ignored_at
  end

  test "ignored_by returns actor from audit log" do
    payment = create_payment(origin: "camt.054")
    assert_nil payment.ignored_by

    payment.ignore!
    assert_equal System.instance, payment.ignored_by

    payment.unignore!
    assert_nil payment.ignored_by

    Current.session = sessions(:ultra)
    payment.ignore!
    assert_equal admins(:ultra), payment.ignored_by
  end

  test "scopes filter ignored, not_ignored, import, manual, refund, and invoice_id_eq" do
    invoice = invoices(:annual_fee)
    manual = create_payment(origin: "manual", invoice: invoice, amount: 10, date: Date.new(2024, 4, 1))
    imported = create_payment(origin: "camt.054", invoice: invoice, amount: 20, date: Date.new(2024, 4, 3))
    ignored_import = create_payment(origin: "camt.054", invoice: invoice, amount: 5, date: Date.new(2024, 4, 4))
    ignored_import.ignore!
    refund = create_payment(origin: "camt.054", invoice: invoice, amount: -5, date: Date.new(2024, 4, 5))

    assert_includes Payment.ignored, ignored_import
    assert_not_includes Payment.ignored, imported

    assert_includes Payment.not_ignored, manual
    assert_includes Payment.not_ignored, imported
    assert_not_includes Payment.not_ignored, ignored_import

    assert_includes Payment.manual, manual
    assert_not_includes Payment.manual, imported
    assert_not_includes Payment.manual, ignored_import

    assert_includes Payment.import, imported
    assert_includes Payment.import, refund
    assert_not_includes Payment.import, manual
    assert_not_includes Payment.import, ignored_import

    assert_includes Payment.refund, refund
    assert_not_includes Payment.refund, imported

    assert_equal [ manual, imported, ignored_import, refund ], Payment.invoice_id_eq(invoice.id).to_a
  end
end
