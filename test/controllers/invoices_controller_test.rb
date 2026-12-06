# frozen_string_literal: true

require "test_helper"

class InvoicesControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "admin.acme.test"
  end

  def login(admin)
    session = Session.create!(
      admin_email: admin.email,
      remote_addr: "127.0.0.1",
      user_agent: "Test Browser")
    get "/sessions/#{session.generate_token_for(:redeem)}"
  end

  test "update redistributes, enqueues a PDF refresh, and redirects to show" do
    invoice = invoices(:other_closed)
    item = invoice_items(:other_closed_item)
    travel 2.seconds

    login admins(:ultra)

    assert_enqueued_jobs 1, only: Billing::InvoiceRefreshJob do
      patch invoice_path(invoice), params: {
        invoice: {
          date: invoice.date,
          items_attributes: {
            "0" => { id: item.id, description: item.description, amount: "25" }
          }
        }
      }
    end

    invoice.reload
    assert_redirected_to invoice_path(invoice)
    assert_equal 25, invoice.amount
    assert invoice.open?
    assert_equal 10, invoice.paid_amount
    assert_not invoice.pdf_current?
  end

  test "show polls the PDF preview while it is stale" do
    enable_invoice_pdf
    invoice = create_other_invoice(amount: 10)
    invoice.refresh_later
    login admins(:ultra)

    get invoice_path(invoice)

    assert_response :success
    assert_includes response.body, 'data-controller="auto-refresh"'
    assert_select "svg.spinner"
    assert_select "canvas.invoice-preview-page", count: 0
  end

  test "show embeds the current invoice PDF" do
    enable_invoice_pdf
    invoice = create_other_invoice(amount: 10)
    login admins(:ultra)

    get invoice_path(invoice)

    assert_response :success
    assert_select "canvas.invoice-preview-page[data-invoice-preview-target=canvas]"
    assert_select ".invoice-preview-text", count: 0
    assert_select "[data-controller=invoice-preview][data-invoice-preview-src-value='#{pdf_invoice_path(invoice)}'][data-invoice-preview-worker-value][data-invoice-preview-script-value]", count: 0
    assert_select "iframe", count: 0
    assert_select "img.invoice-preview-page", count: 0
  end

  test "invalid update does not enqueue a PDF refresh" do
    invoice = invoices(:other_closed)
    item = invoice_items(:other_closed_item)

    login admins(:ultra)

    assert_no_enqueued_jobs only: Billing::InvoiceRefreshJob do
      patch invoice_path(invoice), params: {
        invoice: {
          date: "",
          items_attributes: {
            "0" => { id: item.id, description: item.description, amount: "25" }
          }
        }
      }
    end

    assert_response :unprocessable_entity
    assert_equal 10, invoice.reload.amount
  end

  test "new form selects the first tab and disables the others server-side" do
    login admins(:ultra)

    get new_invoice_path

    assert_response :success
    assert_select "a[aria-controls=activity_participation][aria-selected=true]"
    assert_select "fieldset#activity_participation:not([disabled])"
    assert_select "fieldset#items[disabled]"
    assert_select "input#invoice_missing_activity_participations_count[required]"
  end

  test "new form opens the Other tab when entity_type is Other" do
    login admins(:ultra)

    get new_invoice_path(member_id: members(:john).id, entity_type: "Other")

    assert_response :success
    assert_select "a[aria-controls=items][aria-selected=true]"
    assert_select "fieldset#items:not([disabled])"
    assert_select "fieldset#activity_participation[disabled]"
  end

  test "show renders mail deliveries show more without a relative translation lookup" do
    invoice = invoices(:annual_fee)
    5.times do |n|
      MailDelivery.deliver!(member: invoice.member, mailable: invoice, action: "created")
        .update!(subject: "Invoice created #{n}")
    end
    login admins(:ultra)

    get invoice_path(invoice)

    assert_response :success
    assert_select ".table-more a[href='#{mail_deliveries_path(mailable_type: "Invoice", mailable_id: invoice.id)}'][title='show more']"
  end

  test "pdf action stays on show while the PDF is stale" do
    enable_invoice_pdf
    invoice = create_other_invoice(amount: 10)
    invoice.refresh_later
    login admins(:ultra)

    get pdf_invoice_path(invoice)

    assert_redirected_to invoice_path(invoice)
  end

  test "pdf action serves the current invoice PDF inline" do
    enable_invoice_pdf
    invoice = create_other_invoice(amount: 10)
    login admins(:ultra)

    get pdf_invoice_path(invoice)

    assert_response :success
    assert_equal "application/pdf", response.media_type
    assert_includes response.headers["Content-Disposition"], "inline"
    assert_equal "SAMEORIGIN", response.headers["X-Frame-Options"]
    assert_equal invoice.pdf_file.download, response.body
  end

  test "index shows the missing IBAN warning in the admin warning pane" do
    org(iban: nil)
    login admins(:ultra)

    get invoices_path

    assert_response :success
    assert_select ".admin-page-warning > .admin-warning-pane", count: 1
    assert_select ".admin-warning-pane > .admin-warning-pane-icon", count: 1
    assert_select ".admin-warning-pane a[href=?]", edit_organization_path(:invoice)
    assert_select ".admin-warning-pane", text: /QR-IBAN/
    assert_select ".pane--warning", count: 0
  end

  test "index omits the IBAN warning when it is configured" do
    login admins(:ultra)

    get invoices_path

    assert_response :success
    assert_select ".admin-warning-pane", count: 0
  end

  test "index shows the EBICS no-data warning pane when active EBICS connection has no data" do
    BankConnection.delete_all
    BankConnection.create!(
      provider: "ebics",
      active: true,
      state: "ready",
      health_status: "warning",
      credentials: synthetic_ebics_credentials,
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
          "finalized_at" => 8.days.ago.iso8601
        }
      })
    login admins(:ultra)

    get invoices_path

    assert_response :success
    assert_select ".admin-page-warning > .admin-warning-pane", count: 1
    assert_select ".admin-warning-pane a[href=?]", organization_path(anchor: "bank_connection")
    assert_select ".admin-warning-pane a[href=?]", handbook_page_path("billing", anchor: "ebics-no-data")
    assert_select ".admin-warning-pane", text: /daily camt\.054 report delivery/
  end

  test "shop order filter includes a group invoice and does not add a second object" do
    travel_to "2024-04-10"
    members(:jane).update!(shop_invoice_period: "month")
    order = create_shop_order(member: members(:jane), delivery: deliveries(:monday_1))
    invoice = Shop::OrderGroup.invoice_orders!([ order ], send_email: false).invoice
    perform_enqueued_jobs
    login admins(:ultra)

    get invoices_path, params: { scope: :all }

    assert_response :success
    options = css_select("select[name='q[entity_type_eq]'] option").map(&:text)
    assert_equal 1, options.count { |text| text == I18n.t("shop.title_orders", count: 1) }
    assert_not_includes options, "Shop::OrderGroup"

    get invoices_path, params: { scope: :all, q: { entity_type_eq: "Shop::Order" } }

    assert_response :success
    assert_select "a[href='#{invoice_path(invoice)}']"
  end

  test "sepa_pain_all is allowed for read-only admin" do
    travel_to "2024-01-01"
    german_org(sepa_creditor_identifier: "DE98ZZZ09999999999")
    member = members(:anna)
    member.update!(language: "de", country_code: "DE")
    member.sepa_mandates.create!(
      iban: "DE21500500009876543210",
      umr: "123456",
      signed_on: Date.parse("2023-12-24"),
      source: "admin")
    create_annual_fee_invoice(member: member.reload)
    login admins(:external)

    get sepa_pain_all_invoices_path(scope: "open")

    assert_response :success
    assert_equal "application/xml", response.media_type
  end
end
