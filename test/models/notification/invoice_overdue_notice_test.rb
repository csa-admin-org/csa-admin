# frozen_string_literal: true

require "test_helper"

class Notification::InvoiceOverdueNoticeTest < ActiveSupport::TestCase
  test "staggers per-invoice jobs one second apart" do
    open_invoices = Invoice.open.order(:id).to_a
    assert open_invoices.many?, "Test requires more than one open invoice"

    freeze_time do
      Current.org.stub(:send_invoice_overdue_notice?, true) do
        Notification::InvoiceOverdueNotice.notify
      end

      jobs = enqueued_jobs.select { |job| job["job_class"] == "Billing::InvoiceOverdueNoticeJob" }
      assert_equal open_invoices.size, jobs.size

      jobs.each_with_index do |job, index|
        assert_in_delta index.seconds.from_now.to_f, job[:at].to_f, 0.001
      end
    end
  end

  test "skips sending while bank connection is errored, keeps template enabled, and resumes after payment import" do
    template = mail_templates(:invoice_overdue_notice)
    template.update!(active: true)
    connection = create_active_bank_connection(health_status: "healthy", last_import_succeeded_at: 1.day.ago)

    connection.mark_error!(StandardError.new("bank error"), operation_kind: "payment_download")

    assert_no_enqueued_jobs only: Billing::InvoiceOverdueNoticeJob do
      Notification::InvoiceOverdueNotice.notify
    end
    assert_not template.reload.active?
    assert template[:active]

    # A non-import operation resetting health_status does not resume notices before payments are fetched
    connection.mark_upload_succeeded!(invoice_id: 1, order_id: "N001")
    assert_no_enqueued_jobs only: Billing::InvoiceOverdueNoticeJob do
      Notification::InvoiceOverdueNotice.notify
    end

    # Once payments are imported again, sending resumes automatically
    connection.mark_import_succeeded!(files_count: 1)
    assert template.reload.active?
    assert_enqueued_jobs Invoice.open.count, only: Billing::InvoiceOverdueNoticeJob do
      Notification::InvoiceOverdueNotice.notify
    end
  end

  test "skips sending during ebics no-data warning and resumes once data arrives" do
    template = mail_templates(:invoice_overdue_notice)
    template.update!(active: true)
    connection = BankConnection.create!(
      provider: "ebics",
      active: true,
      state: "ready",
      health_status: "healthy",
      credentials: synthetic_ebics_credentials(user_id: "PARTICIPANTID", partner_id: "CLIENTID"),
      settings: {
        "protocol" => "H005",
        "downloads" => {
          "payments" => {
            "mode" => "btf",
            "btf" => Billing::EBICS::Btf::Presets.camt054(service_name: "REP", scope: "CH", version: "04")
          }
        }
      },
      last_no_data_at: 1.hour.ago,
      status_details: {
        "onboarding" => {
          "state" => "finalized",
          "finalized_at" => 10.days.ago.iso8601
        }
      })

    assert_no_enqueued_jobs only: Billing::InvoiceOverdueNoticeJob do
      Notification::InvoiceOverdueNotice.notify
    end
    assert_not template.reload.active?
    assert template[:active]

    connection.mark_import_succeeded!(files_count: 1)
    assert template.reload.active?
    assert_enqueued_jobs Invoice.open.count, only: Billing::InvoiceOverdueNoticeJob do
      Notification::InvoiceOverdueNotice.notify
    end
  end

  private

  def create_active_bank_connection(**attributes)
    BankConnection.delete_all
    BankConnection.create!({
      provider: "mock",
      active: true,
      state: "ready",
      credentials: { password: "secret" }
    }.merge(attributes))
  end
end
