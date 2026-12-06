# frozen_string_literal: true

require "test_helper"

class Scheduled::BillingLocalCurrencyPaymentsProcessorJobTest < ActiveJob::TestCase
  test "skips when local_currency feature is disabled" do
    assert_not Current.org.feature?("local_currency")

    assert_no_difference -> { Payment.count } do
      perform_enqueued_jobs only: Scheduled::BillingLocalCurrencyPaymentsProcessorJob do
        Scheduled::BillingLocalCurrencyPaymentsProcessorJob.perform_later
      end
    end
  end

  test "fetches Radis transactions and creates payments when local_currency feature is enabled" do
    org(
      features: Current.org.features | %i[local_currency],
      local_currency_code: "RAD",
      local_currency_identifier: "133",
      local_currency_wallet: "1234567890abcdef",
      local_currency_secret: "secret-key")
    invoice = invoices(:annual_fee)
    tx_time = Time.zone.local(2024, 4, 5, 12, 0, 0)

    stub_request(:get, LocalCurrency::Radis::PAYMENTS_ENDPOINT_URL)
      .with(
        query: { addr: "0x1234567890abcdef", max_count: "100" },
        headers: { "X-Comchain-Message-Key" => "secret-key" })
      .to_return(
        status: 200,
        body: [
          {
            "hash" => "0xabc123",
            "msg" => invoice.reference.formatted,
            "amount" => "30.0",
            "time" => tx_time.to_i
          },
          {
            "hash" => "0xignored",
            "msg" => "not-a-reference",
            "amount" => "10.0",
            "time" => tx_time.to_i
          }
        ].to_json)

    assert_difference -> { Payment.count }, 1 do
      perform_enqueued_jobs only: Scheduled::BillingLocalCurrencyPaymentsProcessorJob do
        Scheduled::BillingLocalCurrencyPaymentsProcessorJob.perform_later
      end
    end

    payment = Payment.last
    assert_equal "radis", payment.origin
    assert_equal "0xabc123", payment.fingerprint
    assert_equal invoice, payment.invoice
    assert_equal 30, payment.amount
    assert_equal tx_time.to_date, payment.date
  end
end
