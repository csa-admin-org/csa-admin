# frozen_string_literal: true

require "test_helper"

class Billing::InvoiceCancellationJobTest < ActiveJob::TestCase
  test "stamps PDF without sending email when send_email is false" do
    mail_templates(:invoice_cancelled).update!(active: true)
    invoice = invoices(:annual_fee)
    invoice.update_columns(state: Invoice::CANCELED_STATE, canceled_at: Time.current)

    assert_changes -> { invoice.reload.stamped_at } do
      assert_no_difference -> { InvoiceMailer.deliveries.size } do
        perform_enqueued_jobs do
          Billing::InvoiceCancellationJob.perform_later(invoice, send_email: false)
        end
      end
    end
  end

  test "stamps PDF and delivers email when send_email is true and member has billing emails" do
    mail_templates(:invoice_cancelled).update!(active: true)
    invoice = invoices(:annual_fee)
    invoice.update_columns(state: Invoice::CANCELED_STATE, canceled_at: Time.current)

    assert_changes -> { invoice.reload.stamped_at } do
      assert_difference -> { InvoiceMailer.deliveries.size }, 1 do
        perform_enqueued_jobs do
          Billing::InvoiceCancellationJob.perform_later(invoice, send_email: true)
        end
      end
    end

    assert_equal "Canceled invoice ##{invoice.id}", InvoiceMailer.deliveries.last.subject
  end

  test "stamps PDF without sending email when member has no billing emails" do
    mail_templates(:invoice_cancelled).update!(active: true)
    invoice = invoices(:annual_fee)
    invoice.member.update!(emails: "", billing_email: "")
    invoice.update_columns(state: Invoice::CANCELED_STATE, canceled_at: Time.current)

    assert_changes -> { invoice.reload.stamped_at } do
      assert_no_difference -> { InvoiceMailer.deliveries.size } do
        perform_enqueued_jobs do
          Billing::InvoiceCancellationJob.perform_later(invoice, send_email: true)
        end
      end
    end
  end
end
