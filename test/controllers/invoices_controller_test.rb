# frozen_string_literal: true

require "test_helper"

class InvoicesControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "admin.acme.test"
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

  test "show renders mail deliveries show more without a relative translation lookup" do
    invoice = invoices(:annual_fee)
    5.times do |n|
      MailDelivery.deliver!(member: invoice.member, mailable: invoice, action: "created")
        .update!(subject: "Invoice created #{n}")
    end
    login admins(:ultra)

    get invoice_path(invoice)

    assert_response :success
    assert_select ".table-more a.table-more-link[href='#{mail_deliveries_path(mailable_type: "Invoice", mailable_id: invoice.id)}']", text: "Show all"
  end

  test "pdf action stays on show while the PDF is stale" do
    stub_invoice_pdf
    invoice = create_other_invoice(amount: 10)
    invoice.refresh_later
    login admins(:ultra)

    get pdf_invoice_path(invoice)

    assert_redirected_to invoice_path(invoice)
  end

  test "pdf action serves the current invoice PDF inline" do
    stub_invoice_pdf
    invoice = create_other_invoice(amount: 10)
    login admins(:ultra)

    get pdf_invoice_path(invoice)

    assert_response :success
    assert_equal "application/pdf", response.media_type
    assert_includes response.headers["Content-Disposition"], "inline"
    assert_equal "SAMEORIGIN", response.headers["X-Frame-Options"]
    assert_equal invoice.pdf_file.download, response.body
  end

  test "pdf action serves the replacement PDF when the file disappears mid-download" do
    stub_invoice_pdf
    invoice = create_other_invoice(amount: 10)
    replacement = "%PDF-1.4\nreplacement\n%%EOF\n"
    login admins(:ultra)

    with_missing_invoice_pdf_on_first_download(invoice, replacement:) do |downloads|
      get pdf_invoice_path(invoice)

      assert_response :success
      assert_equal "application/pdf", response.media_type
      assert_includes response.headers["Content-Disposition"], "inline"
      assert_equal replacement, response.body
      assert_equal 2, downloads.size
      assert_not_equal downloads.first, downloads.last
    end

    assert_equal replacement, invoice.reload.pdf_file.download
  end

  test "pdf action raises when the invoice PDF file stays missing" do
    stub_invoice_pdf
    invoice = create_other_invoice(amount: 10)
    login admins(:ultra)

    with_missing_invoice_pdf_on_first_download(invoice) do |downloads|
      assert_raises(ActiveStorage::FileNotFoundError) do
        get pdf_invoice_path(invoice)
      end

      assert_equal 2, downloads.size
      assert_equal downloads.first, downloads.last
    end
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

  test "membership invoice show explains to edit the membership and uses a re-bill confirm" do
    travel_to "2024-06-01"
    invoice = create_membership_invoice(membership_amount_fraction: 2)
    invoice.update!(sent_at: Time.current)
    login admins(:ultra)

    get invoice_path(invoice)

    assert_response :success
    assert_select ".admin-info-pane", text: /edit the membership/
    assert_select ".admin-info-pane a[href='#{edit_membership_path(invoice.entity)}']", text: "edit the membership"
    assert_select ".admin-info-pane a[href='#{handbook_page_path("billing", anchor: "billing-cookbook")}'][title='Handbook']"
    assert_select ".admin-info-pane", text: /Which button\?/, count: 0
    assert_cancel_confirm invoice,
      "Canceling this membership invoice re-bills the same amount on the next billing day. Edit the membership first if the amount should change. Continue?"
  end

  test "past fiscal year membership invoice explains Other invoice and manual payment" do
    travel_to "2024-06-01"
    invoice = create_membership_invoice(
      entity: memberships(:john_past),
      membership_amount_fraction: 1)
    invoice.update!(sent_at: Time.current)
    login admins(:ultra)

    get invoice_path(invoice)

    assert_response :success
    assert_select ".admin-info-pane", text: /closed fiscal year/
    assert_select ".admin-info-pane a[href='#{new_invoice_path(member_id: invoice.member_id, entity_type: "Other")}']", text: 'an "Other" invoice'
    assert_select ".admin-info-pane a[href='#{handbook_page_path("billing", anchor: "manual-invoice")}'][title='Handbook']"
    assert_select ".admin-info-pane", text: /Learn more/, count: 0
    assert_cancel_confirm invoice, "Are you sure? Canceling an invoice cannot be undone."
  end

  test "invoice show explains nightly matching next to the reference" do
    invoice = create_other_invoice(amount: 10)
    login admins(:ultra)

    get invoice_path(invoice)

    assert_response :success
    assert_includes response.body, invoice.reference.formatted
    assert_includes response.body, "Payments are imported nightly. Only transfers with this reference are matched."
    assert_not_includes response.body, "Radis payments are imported nightly."
  end

  test "invoice show uses the Radis matching note when the invoice is in Radis" do
    Current.org.update!(
      features: Current.org.features | [ :local_currency ],
      local_currency_code: "RAD",
      local_currency_identifier: "1",
      local_currency_wallet: "abc",
      local_currency_secret: "secret")
    invoice = create_other_invoice(amount: 10)
    invoice.update_columns(currency_code: "RAD")
    login admins(:ultra)

    get invoice_path(invoice)

    assert_response :success
    assert_includes response.body, invoice.reference.formatted
    assert_includes response.body, "Radis payments are imported nightly. Only transfers with this reference are matched."
    assert_not_includes response.body, "Payments are imported nightly."
  end

  test "other invoice cancel confirm stays generic and has no membership callout" do
    travel_to "2024-06-01"
    invoice = create_other_invoice(amount: 10)
    invoice.update!(sent_at: Time.current)
    login admins(:ultra)

    get invoice_path(invoice)

    assert_response :success
    assert_select ".admin-info-pane", count: 0
    assert_cancel_confirm invoice, "Are you sure? Canceling an invoice cannot be undone."
  end

  test "explains why an older entity invoice cannot be canceled" do
    travel_to "2024-01-01"
    invoice = create_membership_invoice(membership_amount_fraction: 2)
    create_membership_invoice
    login admins(:ultra)

    get invoice_path(invoice)

    assert_response :success
    assert_select "button.action-item-button[disabled]:not(.destructive)", text: "Cancel"
    assert_select "[data-tooltip-target='content']",
      text: "This invoice cannot be canceled because a more recent invoice exists for the same membership or participation. Cancel or delete the most recent invoice first."
    assert_select "form[action='#{cancel_invoice_path(invoice)}']", count: 0
  end

  test "shows manual SEPA XML export when bank connection cannot upload" do
    BankConnection.delete_all
    german_org(sepa_creditor_identifier: "DE98ZZZ09999999999")
    BankConnection.create!(
      provider: "bunq",
      active: true,
      state: "ready",
      credentials: { api_key: "secret" })
    member = members(:anna)
    member.update!(language: "de", country_code: "DE")
    member.sepa_mandates.create!(
      iban: "DE21500500009876543210",
      umr: "123456",
      signed_on: Date.parse("2023-12-24"),
      source: "admin")
    invoice = create_annual_fee_invoice(member: member.reload)
    login admins(:ultra)

    get invoice_path(invoice)

    assert_response :success
    assert_select "a[href='#{sepa_pain_invoice_path(invoice)}']", text: "SEPA Direct Debit (XML)"
    assert_not_includes response.body, "Send order to the bank"
    assert_not_includes response.body, "Only transfers with this reference are matched."

    get invoices_path(scope: "open")

    assert_response :success
    assert_select "a[href='#{sepa_pain_all_invoices_path(scope: "open")}']", text: "SEPA Direct Debit (XML)"
  end

  test "shows manual SEPA upload button with paused hint for reopened invoice" do
    BankConnection.delete_all
    german_org(sepa_creditor_identifier: "DE98ZZZ09999999999")
    BankConnection.create!(
      provider: "mock",
      active: true,
      state: "ready",
      credentials: { password: "secret" })
    member = members(:anna)
    member.update!(language: "de", country_code: "DE")
    member.sepa_mandates.create!(
      iban: "DE21500500009876543210",
      umr: "123456",
      signed_on: Date.parse("2023-12-24"),
      source: "admin")
    invoice = create_annual_fee_invoice(member: member.reload)
    invoice.update!(sent_at: 5.days.ago, reopened_at: Time.current)
    login admins(:ultra)

    get invoice_path(invoice)

    assert_response :success
    assert_select "form[action='#{upload_sepa_direct_debit_order_invoice_path(invoice)}']"
    assert_includes response.body, "Automatic upload is paused because this invoice was reopened. Upload it manually once clarified with the member."
    assert_not_includes response.body, "automatically uploaded to the bank"
  end

  test "shows reopened-after-upload SEPA hint when an already uploaded invoice is reopened" do
    BankConnection.delete_all
    german_org(sepa_creditor_identifier: "DE98ZZZ09999999999")
    BankConnection.create!(
      provider: "mock",
      active: true,
      state: "ready",
      credentials: { password: "secret" })
    member = members(:anna)
    member.update!(language: "de", country_code: "DE")
    member.sepa_mandates.create!(
      iban: "DE21500500009876543210",
      umr: "123456",
      signed_on: Date.parse("2023-12-24"),
      source: "admin")
    invoice = create_annual_fee_invoice(member: member.reload)
    invoice.update!(
      sent_at: 10.days.ago,
      sepa_direct_debit_order_id: "N00S",
      sepa_direct_debit_order_uploaded_at: 5.days.ago,
      sepa_direct_debit_submission_state: "submitted",
      reopened_at: Time.current)
    login admins(:ultra)

    get invoice_path(invoice)

    assert_response :success
    assert_select "form[action='#{upload_sepa_direct_debit_order_invoice_path(invoice)}']", count: 0
    assert_includes response.body, "This invoice was reopened after its direct debit order was uploaded and will not be automatically debited again. Clarify with the member to settle the remaining balance."
  end

  test "new invoice form offers an object type select" do
    login admins(:ultra)

    get new_invoice_path

    assert_response :success
    assert_select "select#invoice_entity_type[data-controller='invoice-entity-type'][data-action='change->invoice-entity-type#showTab']"
    assert_select "select#invoice_entity_type option", text: I18n.t("invoices.entity_type_prompt")
    assert_select "select#invoice_entity_type option", text: I18n.t("activities.halfday_work.other")
    assert_select "select#invoice_entity_type option", text: I18n.t("invoices.entity_type.other")
    assert_select "select#invoice_entity_type option", text: I18n.t("invoices.entity_type.share"), count: 0
  end

  test "new invoice for a participation keeps the object type hidden" do
    participation = activity_participations(:john_harvest)
    login admins(:ultra)

    get new_invoice_path(activity_participation_id: participation.id)

    assert_response :success
    assert_select "select#invoice_entity_type", count: 0
    assert_select "input[type=hidden][name='invoice[entity_type]'][value='ActivityParticipation']"
  end

  test "empty invoice create asks to choose an object type" do
    login admins(:ultra)

    assert_no_difference -> { Invoice.count } do
      post invoices_path, params: {
        invoice: {
          member_id: members(:john).id,
          date: "2024-06-01",
          entity_type: ""
        }
      }
    end

    assert_response :unprocessable_entity
    assert_select "ul.errors li", text: "Object must be chosen"
    assert_select "li#invoice_entity_type_input.error p#invoice_entity_type_error.inline-errors", text: "must be chosen"
    assert_select "select#invoice_entity_type[aria-invalid='true'][aria-describedby='invoice_entity_type_error']"
    assert_not_includes response.body, "is not included in the list"
  end

  test "activity invoice without a participant count highlights that field" do
    login admins(:ultra)

    assert_no_difference -> { Invoice.count } do
      post invoices_path, params: {
        invoice: {
          member_id: members(:john).id,
          date: "2024-06-01",
          entity_type: "ActivityParticipation"
        }
      }
    end

    assert_response :unprocessable_entity
    assert_select "li#invoice_missing_activity_participations_count_input p.inline-errors", text: /can't be blank/
    assert_select "#activity_participation:not(.is-hidden)"
    assert_not_includes response.body, "is not included in the list"
  end

  test "other invoice without items highlights the items section" do
    login admins(:ultra)

    assert_no_difference -> { Invoice.count } do
      post invoices_path, params: {
        invoice: {
          member_id: members(:john).id,
          date: "2024-06-01",
          entity_type: "Other"
        }
      }
    end

    assert_response :unprocessable_entity
    assert_select "ul.errors li", text: "Items can't be blank"
    assert_select "#items:not(.is-hidden) p#invoice_items_error.inline-errors", text: "can't be blank"
    assert_not_includes response.body, "is not included in the list"
  end

  test "item rows choose an other invoice when the object type is left blank" do
    login admins(:ultra)

    assert_difference -> { Invoice.count }, 1 do
      post invoices_path, params: {
        invoice: {
          member_id: members(:john).id,
          date: "2024-06-01",
          entity_type: "",
          items_attributes: {
            "0" => { description: "Tomatoes", amount: "12.5" }
          }
        }
      }
    end

    invoice = Invoice.order(:id).last
    assert_redirected_to invoice_path(invoice)
    assert_equal "Other", invoice.entity_type
    assert_equal 12.5, invoice.amount
  end

  test "blank nested item create renders validation errors" do
    login admins(:ultra)

    assert_no_difference -> { Invoice.count } do
      post invoices_path, params: {
        invoice: {
          member_id: members(:john).id,
          date: "2024-06-01",
          entity_type: "",
          items_attributes: {
            "0" => { description: "", amount: "" }
          }
        }
      }
    end

    assert_response :unprocessable_entity
    assert_select "li#invoice_items_attributes_0_description_input p.inline-errors", text: /can't be blank/
    assert_select "li#invoice_items_attributes_0_amount_input p.inline-errors", text: /can't be blank/
    assert_not_includes response.body, "must be chosen"
  end

  test "blank nested item update renders validation errors" do
    invoice = create_invoice(
      member: members(:john),
      entity_type: "Other",
      items_attributes: {
        "0" => { description: "Tomatoes", amount: "12.5" }
      })
    item = invoice.items.sole
    login admins(:ultra)

    patch invoice_path(invoice), params: {
      invoice: {
        items_attributes: {
          "0" => { id: item.id, description: "Tomatoes", amount: "" }
        }
      }
    }

    assert_response :unprocessable_entity
    assert_select "li#invoice_items_attributes_0_amount_input p.inline-errors", text: /can't be blank/
    assert_equal 12.5, invoice.reload.amount
  end

  test "blank nested attachment create renders validation errors" do
    login admins(:ultra)

    assert_no_difference -> { Invoice.count } do
      post invoices_path, params: {
        invoice: {
          member_id: members(:john).id,
          date: "2024-06-01",
          items_attributes: {
            "0" => { description: "Tomatoes", amount: "12.5" }
          },
          attachments_attributes: {
            "0" => { file: "" }
          }
        }
      }
    end

    assert_response :unprocessable_entity
    assert_select "li#invoice_attachments_attributes_0_file_input p.inline-errors", text: /can't be blank/
  end

  test "invoice form shows a base error once" do
    org(iban: nil)
    login admins(:ultra)

    post invoices_path, params: {
      invoice: {
        member_id: "",
        date: "",
        items_attributes: {
          "0" => { description: "", amount: "" }
        }
      }
    }

    assert_response :unprocessable_entity
    assert_select "ul.errors", count: 1
    assert_select "ul.errors li", text: "Your IBAN number is not configured", count: 1
  end

  test "creates an invoice for a rejected activity participation" do
    travel_to "2024-09-01"
    participation = activity_participations(:john_harvest)
    participation.reject!(admins(:super))
    login admins(:ultra)

    get activity_participation_path(participation)
    assert_response :success
    new_path = new_invoice_path(activity_participation_id: participation.id, anchor: "activity_participation")
    assert_select "a[href='#{new_path}']", text: "Invoice"

    get new_invoice_path(activity_participation_id: participation.id)
    assert_response :success

    perform_enqueued_jobs do
      post invoices_path, params: {
        invoice: {
          member_id: participation.member_id,
          entity_id: participation.id,
          entity_type: "ActivityParticipation",
          date: Date.current,
          activity_price: Current.org.activity_price,
          comment: "Forgot to come."
        }
      }
    end

    invoice = Invoice.last
    assert_redirected_to invoice_path(invoice)
    follow_redirect!
    assert_response :success
    assert_includes response.body, "John Doe"
    assert_includes response.body, "Participation ##{participation.id}"
    assert_includes response.body, "CHF\u00A0100.00"
    assert_includes response.body, "Forgot to come."
  end

  test "updates an unsent other invoice without waiting for the PDF" do
    stub_invoice_pdf
    invoice = create_other_invoice(amount: 10)
    original_blob_id = invoice.pdf_file.blob_id
    travel 2.seconds
    login admins(:ultra)
    get edit_invoice_path(invoice)
    assert_response :success

    assert_enqueued_jobs 1, only: Billing::InvoiceRefreshJob do
      patch invoice_path(invoice), params: {
        invoice: {
          items_attributes: {
            "0" => { id: invoice.items.sole.id, amount: "25" }
          }
        }
      }
    end

    assert_redirected_to invoice_path(invoice)
    follow_redirect!
    assert_response :success
    assert_includes response.body, "CHF\u00A025.00"
    assert_select "[data-controller='auto-refresh']"
    assert_select "form[action='#{send_email_invoice_path(invoice)}']", count: 0
    assert_equal 25, invoice.reload.amount

    perform_enqueued_jobs only: Billing::InvoiceRefreshJob
    get invoice_path(invoice)

    assert_response :success
    assert_includes response.body, "CHF\u00A025.00"
    assert_select "form[action='#{send_email_invoice_path(invoice)}'] button", text: /Send/
    assert_not_equal original_blob_id, invoice.reload.pdf_file.blob_id
    assert invoice.pdf_current?
  end

  test "date filter labels the start and the end and footer lists CSV and ZIP exports" do
    login admins(:ultra)

    get invoices_path

    assert_response :success
    assert_select "span#q_date_label.label", text: "Date"
    assert_select ".filters-form-input-group[role='group'][aria-labelledby='q_date_label']" do
      assert_select "label.filters-form-range-label[for='q_date_gteq']", text: "From"
      assert_select "label.filters-form-range-label[for='q_date_lteq']", text: "To"
      assert_select "input#q_date_gteq[type=date]"
      assert_select "input#q_date_lteq[type=date]"
    end
    assert_select ".paginated-collection-footer a.export-link", text: "CSV"
    assert_select ".paginated-collection-footer a.export-link", text: "ZIP"
  end

  private

  def assert_cancel_confirm(invoice, expected)
    assert_select "form[action='#{cancel_invoice_path(invoice)}'] button[data-confirm=?]", expected
  end

  def with_missing_invoice_pdf_on_first_download(invoice, replacement: nil)
    blob = invoice.pdf_file.blob
    service = blob.service
    old_key = blob.key
    downloads = []
    handled = false
    download_pdf = service.class.instance_method(:download)

    service.stub(:download, ->(key, &block) {
      downloads << key
      if key == old_key && !handled
        handled = true
        attach_replacement_invoice_pdf(invoice, replacement) if replacement
        service.delete(old_key)
      end
      download_pdf.bind_call(service, key, &block)
    }) do
      yield downloads
    end
  end

  def attach_replacement_invoice_pdf(invoice, replacement)
    invoice.pdf_file.attach(
      io: StringIO.new(replacement),
      filename: invoice.pdf_filename,
      content_type: "application/pdf")
  end
end
