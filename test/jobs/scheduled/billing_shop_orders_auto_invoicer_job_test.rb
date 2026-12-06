# frozen_string_literal: true

require "test_helper"

class Scheduled::BillingShopOrdersAutoInvoicerJobTest < ActiveJob::TestCase
  test "skips when org has no IBAN" do
    org(iban: nil, shop_order_automatic_invoicing_delay_in_days: 0)
    create_shop_order

    assert_no_enqueued_jobs only: [ Billing::ShopOrderAutoInvoicerJob, Billing::ShopOrderGroupInvoicerJob ] do
      perform_enqueued_jobs only: Scheduled::BillingShopOrdersAutoInvoicerJob do
        Scheduled::BillingShopOrdersAutoInvoicerJob.perform_later
      end
    end
  end

  test "skips when shop feature is disabled" do
    org(features: Current.org.features - %i[shop], shop_order_automatic_invoicing_delay_in_days: 0)
    create_shop_order

    assert_no_enqueued_jobs only: [ Billing::ShopOrderAutoInvoicerJob, Billing::ShopOrderGroupInvoicerJob ] do
      perform_enqueued_jobs only: Scheduled::BillingShopOrdersAutoInvoicerJob do
        Scheduled::BillingShopOrdersAutoInvoicerJob.perform_later
      end
    end
  end

  test "enqueues auto invoicer only for pending orders without invoice period plus group invoicer" do
    org(shop_order_automatic_invoicing_delay_in_days: 0)
    members(:john).update!(shop_invoice_period: "month")

    pending_order = create_shop_order(member: members(:jane), state: "pending")
    _cart_order = create_shop_order(member: members(:bob), state: "cart")
    _invoiced_order = create_shop_order(member: members(:anna), state: "invoiced")
    _grouped_order = create_shop_order(member: members(:john), state: "pending")

    assert_enqueued_jobs 1, only: Billing::ShopOrderAutoInvoicerJob do
      assert_enqueued_jobs 1, only: Billing::ShopOrderGroupInvoicerJob do
        perform_enqueued_jobs only: Scheduled::BillingShopOrdersAutoInvoicerJob do
          Scheduled::BillingShopOrdersAutoInvoicerJob.perform_later
        end
      end
    end

    job = enqueued_jobs.find { |j| j["job_class"] == "Billing::ShopOrderAutoInvoicerJob" }
    assert_equal pending_order.to_global_id.to_s, job["arguments"].first.fetch("_aj_globalid")
  end

  test "skips per-order auto invoicer but enqueues group invoicer when delay is nil" do
    org(shop_order_automatic_invoicing_delay_in_days: nil)
    create_shop_order(member: members(:jane), state: "pending")

    assert_no_enqueued_jobs only: Billing::ShopOrderAutoInvoicerJob do
      assert_enqueued_jobs 1, only: Billing::ShopOrderGroupInvoicerJob do
        perform_enqueued_jobs only: Scheduled::BillingShopOrdersAutoInvoicerJob do
          Scheduled::BillingShopOrdersAutoInvoicerJob.perform_later
        end
      end
    end
  end
end
