# frozen_string_literal: true

require "test_helper"

class Billing::MemberInvoicerJobTest < ActiveJob::TestCase
  test "invoices shares, new member fee, and membership in order and sends emails" do
    travel_to "2024-04-15" # Monday (wday 1), within 3 weeks of jane's last trial basket (2024-04-11)
    mail_templates(:invoice_created)
    org(
      features: Current.org.features | %i[shares new_member_fee],
      share_price: 500,
      recurring_billing_wday: 1)
    basket_sizes(:large).update!(shares_number: 2)
    member = members(:jane)

    assert_difference -> { member.invoices.count }, 3 do
      assert_difference -> { InvoiceMailer.deliveries.size }, 3 do
        perform_enqueued_jobs do
          Billing::MemberInvoicerJob.perform_later(member)
        end
      end
    end

    assert_equal %w[Share NewMemberFee Membership], member.invoices.order(:id).pluck(:entity_type)
  end

  test "skips shares and new_member_fee when features are disabled" do
    travel_to "2024-04-15"
    org(
      features: Current.org.features - %i[shares new_member_fee],
      share_price: 500,
      recurring_billing_wday: 1)
    basket_sizes(:large).update!(shares_number: 2)
    member = members(:jane)

    assert_difference -> { member.invoices.count }, 1 do
      perform_enqueued_jobs only: Billing::MemberInvoicerJob do
        Billing::MemberInvoicerJob.perform_later(member)
      end
    end

    assert_equal %w[Membership], member.invoices.pluck(:entity_type)
  end

  test "does nothing when member is not billable" do
    travel_to "2024-04-15"
    org(
      features: Current.org.features | %i[shares new_member_fee],
      share_price: 500,
      recurring_billing_wday: 1)
    member = members(:mary)

    assert_no_difference -> { Invoice.count } do
      perform_enqueued_jobs only: Billing::MemberInvoicerJob do
        Billing::MemberInvoicerJob.perform_later(member)
      end
    end
  end
end
