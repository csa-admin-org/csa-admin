# frozen_string_literal: true

require "test_helper"

class Scheduled::BillingMembersInvoicerJobTest < ActiveJob::TestCase
  test "skips when org has no IBAN" do
    travel_to "2024-04-01" # Monday (wday 1)
    org(iban: nil, recurring_billing_wday: 1)

    assert_no_enqueued_jobs only: Billing::MemberInvoicerJob do
      perform_enqueued_jobs only: Scheduled::BillingMembersInvoicerJob do
        Scheduled::BillingMembersInvoicerJob.perform_later
      end
    end
  end

  test "skips when recurring_billing_wday is nil" do
    travel_to "2024-04-01"
    org(recurring_billing_wday: nil)

    assert_no_enqueued_jobs only: Billing::MemberInvoicerJob do
      perform_enqueued_jobs only: Scheduled::BillingMembersInvoicerJob do
        Scheduled::BillingMembersInvoicerJob.perform_later
      end
    end
  end

  test "skips when current wday does not match recurring_billing_wday" do
    travel_to "2024-04-02" # Tuesday (wday 2)
    org(recurring_billing_wday: 1)

    assert_no_enqueued_jobs only: Billing::MemberInvoicerJob do
      perform_enqueued_jobs only: Scheduled::BillingMembersInvoicerJob do
        Scheduled::BillingMembersInvoicerJob.perform_later
      end
    end
  end

  test "enqueues Billing::MemberInvoicerJob for each member on matching recurring_billing_wday" do
    travel_to "2024-04-01" # Monday (wday 1)
    org(recurring_billing_wday: 1)

    assert_enqueued_jobs Member.count, only: Billing::MemberInvoicerJob do
      perform_enqueued_jobs only: Scheduled::BillingMembersInvoicerJob do
        Scheduled::BillingMembersInvoicerJob.perform_later
      end
    end

    jobs = enqueued_jobs.select { |job| job["job_class"] == "Billing::MemberInvoicerJob" }
    enqueued_member_gids = jobs.map { |job| job["arguments"].first.fetch("_aj_globalid") }
    assert_equal Member.order(:id).map { it.to_global_id.to_s }, enqueued_member_gids.sort_by { it.split("/").last.to_i }
  end
end
