# frozen_string_literal: true

require "test_helper"
require "minitest/mock"

class LocalCurrency::RadisTest < ActiveSupport::TestCase
  setup do
    org(
      features: [ "local_currency" ],
      local_currency_code: "RAD",
      local_currency_identifier: "133",
      local_currency_wallet: "1234567890abcdef",
      local_currency_secret: "radis-secret")
  end

  test "payment_payload" do
    invoice = invoices(:annual_fee)
    assert_equal({
      rp: 133,
      rpb: "comchain:1234567890abcdef",
      amount: "30.0",
      senderMemo: "00 00000 06148 57506 38928 10045",
      recipientMemo: "00 00000 06148 57506 38928 10045"
    }, LocalCurrency::Radis.payment_payload(invoice))
  end

  test "qr_code builds QR image from payment payload with radis logo" do
    invoice = invoices(:annual_fee)
    expected_payload = LocalCurrency::Radis.payment_payload(invoice).to_json
    received_args = nil

    fake_qr = Struct.new(:image).new(:fake_image)
    QRCode.stub(:new, ->(*args, **kwargs) {
      received_args = [ args, kwargs ]
      fake_qr
    }) do
      assert_equal :fake_image, LocalCurrency::Radis.qr_code(invoice)
    end

    assert_equal [ [ expected_payload ], { logo: :radis } ], received_args
  end

  test "payments_data fetches and filters valid blockchain transactions" do
    invoice = invoices(:annual_fee)
    timestamp = Time.zone.local(2024, 5, 10, 12, 0, 0).to_i

    stub_radis_request(
      status: 200,
      body: [
        {
          "hash" => "0xvalid",
          "msg" => invoice.reference.formatted,
          "amount" => "30.0",
          "time" => timestamp
        },
        {
          "hash" => "0xblank",
          "msg" => "",
          "amount" => "15.0",
          "time" => timestamp
        },
        {
          "hash" => "0xinvalid",
          "msg" => "not-a-valid-reference",
          "amount" => "20.0",
          "time" => timestamp
        }
      ].to_json)

    payments = LocalCurrency::Radis.payments_data

    assert_equal 1, payments.size
    payment = payments.first
    assert_equal "radis", payment.origin
    assert_equal "0xvalid", payment.fingerprint
    assert_equal invoice.member_id, payment.member_id
    assert_equal invoice.id, payment.invoice_id
    assert_equal "30.0", payment.amount
    assert_equal Time.at(timestamp).to_date, payment.date
  end

  test "payments_data returns empty array on blank response body" do
    stub_radis_request(status: 200, body: "   ")

    assert_empty LocalCurrency::Radis.payments_data
  end

  test "payments_data reports and returns empty array on invalid JSON" do
    error = ErrorRecorder.new
    stub_radis_request(status: 502, body: "<html>Bad Gateway</html>")

    payments = with_rails_error(error) { LocalCurrency::Radis.payments_data }

    assert_empty payments
    assert_equal 1, error.reports.size
    reported_error, context = error.reports.first
    assert_instance_of JSON::ParserError, reported_error
    assert_equal "<html>Bad Gateway</html>", context[:body]
  end

  test "payments_data reports and returns empty array on timeout" do
    error = ErrorRecorder.new
    stub_request(:get, radis_endpoint_url)
      .with(headers: { "X-COMCHAIN-MESSAGE-KEY" => "radis-secret" })
      .to_timeout

    payments = with_rails_error(error) { LocalCurrency::Radis.payments_data }

    assert_empty payments
    assert_equal 1, error.reports.size
    assert_kind_of Net::OpenTimeout, error.reports.first.first
  end

  private

  def radis_endpoint_url
    "#{LocalCurrency::Radis::PAYMENTS_ENDPOINT_URL}?addr=0x1234567890abcdef&max_count=100"
  end

  def stub_radis_request(status:, body:)
    stub_request(:get, radis_endpoint_url)
      .with(headers: { "X-COMCHAIN-MESSAGE-KEY" => "radis-secret" })
      .to_return(status: status, body: body)
  end
end
