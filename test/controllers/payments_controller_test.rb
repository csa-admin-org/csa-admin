# frozen_string_literal: true

require "test_helper"

class PaymentsControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "admin.acme.test"
    BankConnection.delete_all
  end

  test "new payment skips search on a locked member and keeps the contextual select" do
    login admins(:super)
    invoice = invoices(:other_closed)

    get new_payment_path(invoice_id: invoice.id)

    assert_response :success
    assert_select "select[name='payment[member_id]'][disabled]"
    assert_select "select[name='payment[member_id]'][data-controller*='searchable-select']", count: 0
    assert_select "input[type=hidden][name='payment[member_id]'][value='#{invoice.member_id}']"

    get new_payment_path, headers: { "HTTP_REFERER" => "#{payments_url}?q[invoice_id_eq]=#{invoice.id}" }

    assert_response :success
    assert_select "select[name='payment[member_id]'][data-controller='searchable-select'][data-payment-form-target='member'][data-action='payment-form#clearInvoice']"
    assert_select "input[type=hidden][name='payment[invoice_id]'][value='#{invoice.id}']"
  end

  test "payments index shows warning pane and manual import while in no-data warning state" do
    BankConnection.create!(
      provider: "ebics",
      active: true,
      state: "ready",
      health_status: "warning",
      credentials: synthetic_ebics_credentials,
      settings: h005_payment_settings,
      last_no_data_at: 1.hour.ago,
      status_details: {
        "onboarding" => {
          "state" => "finalized",
          "finalized_at" => 40.days.ago.iso8601
        }
      })
    login admins(:super)

    get payments_path

    assert_response :success
    assert_select ".admin-page-warning > .admin-warning-pane", count: 1
    assert_select "form[action=?]", import_payments_path, count: 1
  end

  test "payments index shows a failed import with the shared bank connection error" do
    BankConnection.create!(
      provider: "ebics",
      active: true,
      state: "ready",
      health_status: "errored",
      last_error_class: "Billing::EBICS::BtfClient::InvalidResponseError",
      credentials: synthetic_ebics_credentials,
      settings: h005_payment_settings)
    login admins(:super)

    get payments_path

    assert_response :success
    assert_select ".panel.alert .bank-connection-error a[href='#{organization_path(anchor: "bank_connection")}']"
    assert_select ".admin-page-warning", count: 0
  end

  test "payments index hides manual import after 30 days once EBICS data has been received for over 7 days" do
    BankConnection.create!(
      provider: "ebics",
      active: true,
      state: "ready",
      health_status: "healthy",
      credentials: synthetic_ebics_credentials,
      settings: h005_payment_settings,
      last_import_succeeded_at: 2.days.ago,
      status_details: {
        "onboarding" => {
          "state" => "finalized",
          "finalized_at" => 40.days.ago.iso8601
        },
        "last_import" => {
          "first_succeeded_at" => 10.days.ago.iso8601
        }
      })
    login admins(:super)

    get payments_path

    assert_response :success
    assert_select ".admin-warning-pane", count: 0
    assert_select "form[action=?]", import_payments_path, count: 0
  end

  test "show renders payment" do
    invoice = create_other_invoice(amount: 10)
    payment = create_payment(member: invoice.member, invoice: invoice, amount: 10)
    login admins(:ultra)

    get payment_path(payment)

    assert_response :success
  end

  private

  def h005_payment_settings
    {
      "protocol" => "H005",
      "downloads" => {
        "payments" => {
          "mode" => "btf",
          "btf" => Billing::EBICS::Btf::Presets.camt054(service_name: "REP", scope: "CH", version: "04")
        }
      }
    }
  end
end
