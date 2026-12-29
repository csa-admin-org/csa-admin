# frozen_string_literal: true

require "test_helper"
require "minitest/mock"
require "ostruct"

class AdminMailerTest < ActionMailer::TestCase
  test "delivery_list_email" do
    delivery = deliveries(:monday_1)
    mail = stub_pdf_delivery_render do
      AdminMailer.with(
        admin: admins(:ultra),
        delivery: delivery
      ).delivery_list_email
    end

    assert_equal "Delivery list of 1 April 2024", mail.subject
    assert_equal [ "info@csa-admin.org" ], mail.to
    assert_equal "admin-delivery-list", mail.tag
    assert_equal "Acme <info@acme.test>", mail[:from].decoded

    body = mail.html_part.body.to_s
    assert_includes body, "(XLSX)"
    assert_includes body, "(PDF)"
    assert_includes body, "Access the delivery page"
    assert_includes body, "https://admin.acme.test/deliveries/#{delivery.id}"
    assert_includes body, "Manage my notifications"

    assert_equal 2, mail.attachments.size
    attachment1 = mail.attachments.first
    assert_equal "delivery-#1-20240401.xlsx", attachment1.filename
    assert_equal "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml", attachment1.content_type
    attachment2 = mail.attachments.second
    assert_equal "sheets-delivery-#1-20240401.pdf", attachment2.filename
    assert_equal "application/pdf", attachment2.content_type
  end

  test "invitation_email" do
    admin = Admin.new(
      name: "Bob",
      language: "en",
      email: "bob@csa-admin.org")

    mail = AdminMailer.with(
      admin: admin,
      action_url: "https://admin.acme.test"
    ).invitation_email

    assert_equal "Invitation to the Acme admin", mail.subject
    assert_equal [ "bob@csa-admin.org" ], mail.to
    assert_equal "admin-invitation", mail.tag
    assert_equal "Acme <info@acme.test>", mail[:from].decoded

    body = mail.body.to_s
    assert_includes body, "Hello Bob,"
    assert_includes body, "bob@csa-admin.org"
    assert_includes body, "Access the admin of Acme"
    assert_includes body, "https://admin.acme.test"
    assert_not_includes body, "Manage my notifications"
  end

  test "invitation_email with demo tenant" do
    admin = Admin.new(
      name: "Bob",
      language: "en",
      email: "bob@csa-admin.org")

    Tenant.stub(:demo?, true) do
      mail = AdminMailer.with(
        admin: admin,
        action_url: "https://admin.acme.test"
      ).invitation_email

      assert_equal "Invitation to the CSA Admin demo", mail.subject

      body = mail.body.to_s
      assert_includes body, "This login link stays valid for one week."
      assert_match %r{<p class="closing">\+\+\n<br />Thibaud</p>}, body
    end
  end

  test "localized admin email greetings are consistent" do
    actions = %i[
      delivery_list_email
      demo_follow_up_email
      ebics_setup_finalized_email
      ebics_setup_submitted_email
      invitation_email
      invoice_overpaid_email
      invoice_third_overdue_notice_email
      membership_trial_cancelation_email
      memberships_renewal_pending_email
      new_absence_email
      new_activity_participation_email
      new_email_suppression_email
      new_registration_email
      new_shop_order_email
      payment_reversal_email
    ]
    greetings = {
      en: "Hello {{ admin.name }},",
      fr: "Salut {{ admin.name }},",
      de: "Hallo {{ admin.name }},",
      it: "Ciao {{ admin.name }},",
      nl: "Hallo {{ admin.name }},"
    }

    greetings.each do |locale, greeting|
      actions.each do |action|
        assert_equal greeting, I18n.t("admin_mailer.#{action}.greeting", locale: locale)
      end
    end
  end



  test "payment reversal terminology is consistent with its notification setting" do
    terms = {
      en: "Payment reversal",
      fr: "Remboursement d'un paiement",
      de: "Zahlungsrückbuchung",
      it: "Storno di pagamento",
      nl: "Betalingsterugboeking"
    }

    terms.each do |locale, term|
      label = I18n.t("admin.notifications.payment_reversal", locale: locale)
      hint = I18n.t("admin.notifications.payment_reversal_hint", locale: locale)
      subject = I18n.t("admin_mailer.payment_reversal_email.subject", locale: locale, number: 42)

      assert_equal term, label
      assert_includes hint.downcase, term.downcase
      assert subject.start_with?(term), "Expected #{locale} subject to start with #{term.inspect}"
    end
  end

  test "invoice_overpaid_email" do
    invoice = invoices(:annual_fee)

    mail = AdminMailer.with(
      admin: admins(:ultra),
      member: invoice.member,
      invoice: invoice
    ).invoice_overpaid_email

    assert_equal "Overpaid invoice ##{invoice.id}", mail.subject
    assert_equal [ "info@csa-admin.org" ], mail.to
    assert_equal "admin-invoice-overpaid", mail.tag
    assert_equal "Acme <info@acme.test>", mail[:from].decoded

    body = mail.body.to_s
    assert_includes body, "Hello Thibaud,"
    assert_includes body, "Invoice ##{invoice.id} from"
    assert_includes body, "received more than its amount"
    assert_includes body, "previous QR reference"
    assert_includes body, "other invoices"
    assert_includes body, "positive balance"
    assert_includes body, "Martha"
    assert_includes body, "Access member page"
    assert_includes body, "https://admin.acme.test/members/#{invoice.member_id}"
    assert_includes body, "https://admin.acme.test/admins/#{admins(:ultra).id}/edit#notifications"
    assert_includes body, "Manage my notifications"
  end

  test "invoice_third_overdue_notice_email" do
    invoice = invoices(:annual_fee)

    mail = AdminMailer.with(
      admin: admins(:ultra),
      invoice: invoice
    ).invoice_third_overdue_notice_email

    assert_equal "Invoice ##{invoice.id}, 3rd reminder sent", mail.subject
    assert_equal [ "info@csa-admin.org" ], mail.to
    assert_equal "admin-invoice-third-overdue-notice", mail.tag
    assert_equal "Acme <info@acme.test>", mail[:from].decoded

    body = mail.body.to_s
    assert_includes body, "Hello Thibaud,"
    assert_includes body, "The 3rd reminder has just been sent for invoice ##{invoice.id}"
    assert_includes body, "Martha"
    assert_includes body, "Access member page"
    assert_includes body, "https://admin.acme.test/members/#{invoice.member_id}"
    assert_includes body, "https://admin.acme.test/admins/#{admins(:ultra).id}/edit#notifications"
    assert_includes body, "Manage my notifications"
  end

  test "payment_reversal_email" do
    payment = payments(:other_closed)

    mail = AdminMailer.with(
      admin: admins(:ultra),
      payment: payment,
      member: payment.member
    ).payment_reversal_email

    assert_equal "Payment reversal for invoice ##{payment.invoice_id}", mail.subject
    assert_equal [ "info@csa-admin.org" ], mail.to
    assert_equal "admin-payment-reversal", mail.tag
    assert_equal "Acme <info@acme.test>", mail[:from].decoded

    body = mail.body.to_s
    assert_includes body, "Hello Thibaud,"
    assert_includes body, "A payment reversal for invoice ##{payment.invoice_id} from <strong>#{payment.member.name}</strong> has been imported. Please review it."
    assert_not_includes body, "Automatic SEPA direct debit upload is paused"
    assert_includes body, "Review payment reversal"
    assert_includes body, "https://admin.acme.test/payments/#{payment.id}"
    assert_includes body, "https://admin.acme.test/admins/#{admins(:ultra).id}/edit#notifications"
    assert_includes body, "Manage my notifications"
  end

  test "payment_reversal_email notes paused SEPA auto-upload with invoice link when reopened without prior upload" do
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
    invoice.update!(sent_at: 10.days.ago)
    create_payment(invoice: invoice, amount: invoice.amount, origin: "camt.053")
    reversal = create_payment(invoice: invoice, amount: -invoice.amount, origin: "camt.053")

    mail = AdminMailer.with(
      admin: admins(:ultra),
      payment: reversal,
      member: member
    ).payment_reversal_email

    body = mail.body.to_s
    assert_includes body, "Automatic SEPA direct debit upload is paused for <a href=\"https://admin.acme.test/invoices/#{invoice.id}\">invoice ##{invoice.id}</a>. Upload it manually once clarified with the member."
  end

  test "payment_reversal_email notes paused SEPA auto-upload with invoice link when reopened after upload" do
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
      sepa_direct_debit_submission_state: "submitted")
    create_payment(invoice: invoice, amount: invoice.amount, origin: "camt.053")
    reversal = create_payment(invoice: invoice, amount: -invoice.amount, origin: "camt.053")

    mail = AdminMailer.with(
      admin: admins(:ultra),
      payment: reversal,
      member: member
    ).payment_reversal_email

    body = mail.body.to_s
    assert_includes body, "Automatic SEPA direct debit upload is paused for <a href=\"https://admin.acme.test/invoices/#{invoice.id}\">invoice ##{invoice.id}</a> and it will not be automatically debited again. Clarify with the member to settle the remaining balance."
  end

  test "new_absence_email" do
    absence = absences(:jane_thursday_5)

    mail = AdminMailer.with(
      admin: admins(:ultra),
      member: absence.member,
      absence: absence
    ).new_absence_email

    assert_equal "New absence", mail.subject
    assert_equal [ "info@csa-admin.org" ], mail.to
    assert_equal "admin-absence-created", mail.tag
    assert_equal "Acme <info@acme.test>", mail[:from].decoded

    body = mail.body.to_s
    assert_includes body, "Hello Thibaud,"
    assert_includes body, "Jane"
    assert_includes body, "from 1 May 2024 to 7 May 2024."
    assert_includes body, "Member's note:<br/>\n  <i>Vacation</i>"
    assert_includes body, "Access the absence page"
    assert_includes body, "https://admin.acme.test/absences/#{absence.id}"
    assert_includes body, "https://admin.acme.test/admins/#{admins(:ultra).id}/edit#notifications"
    assert_includes body, "Manage my notifications"
  end

  test "new_activity_participation_email" do
    mail = AdminMailer.with(
      admin: admins(:ultra),
      activity_participation_ids: [ activity_participations(:jane_harvest).id ]
    ).new_activity_participation_email

    assert_equal "New participation in a ½ day", mail.subject
    assert_equal [ "info@csa-admin.org" ], mail.to
    assert_equal "admin-activity-participation-created", mail.tag
    assert_equal "Acme <info@acme.test>", mail[:from].decoded

    body = mail.body.to_s
    assert_includes body, "Hello Thibaud,"
    assert_includes body, "The member <strong>Jane Doe</strong> has registered for an activity"
    assert_includes body, "<strong>Date:</strong> Monday 1 July 2024"
    assert_includes body, "<strong>Schedule:</strong> 8:30-12:00"
    assert_includes body, "<strong>Activity:</strong> Help with the harvest"
    assert_includes body, "<strong>Description:</strong> Picking vegetables"
    assert_includes body, "<strong>Location:</strong> <a href=\"https://farm.example.com\" target=\"_blank\">Farm</a>"
    assert_includes body, "<strong>Participants:</strong> 1"
    assert_includes body, "<strong>Carpooling:</strong> +41 79 123 45 67 (La Chaux-de-Fonds)"
    assert_includes body, "Member's note:<br/>\n  <i>I will bring my own gloves</i>"
    assert_includes body, "Access the member's participation page"
    assert_includes body, "https://admin.acme.test/activity_participations?q%5Bmember_id_eq%5D=#{members(:jane).id}&amp;scope=future"
    assert_includes body, "https://admin.acme.test/admins/#{admins(:ultra).id}/edit#notifications"
    assert_includes body, "Manage my notifications"
  end

  test "new_email_suppression_email" do
    email_suppression = OpenStruct.new(
      reason: "HardBounce",
      email: "john@doe.com",
      owners: [ members(:john) ]
    )

    mail = AdminMailer.with(
      admin: admins(:ultra),
      email_suppression: email_suppression
    ).new_email_suppression_email

    assert_equal "Email rejected (HardBounce)", mail.subject
    assert_equal [ "info@csa-admin.org" ], mail.to
    assert_equal "admin-email-suppression-created", mail.tag
    assert_equal "Acme <info@acme.test>", mail[:from].decoded

    body = mail.body.to_s
    assert_includes body, "Hello Thibaud,"
    assert_includes body, "Email rejected (HardBounce)</h1>\n\n<p>Hello Thibaud,</p>\n\n<p>The email address <strong>john@doe.com</strong> was rejected during the last message delivery for the following reason: <strong>HardBounce</strong>.</p>"
    assert_includes body, "Member: John Doe"
    assert_includes body, "https://admin.acme.test/members/#{members(:john).id}"
    assert_includes body, "https://admin.acme.test/admins/#{admins(:ultra).id}/edit#notifications"
    assert_includes body, "Manage my notifications"
  end

  test "new_email_suppression_email links admin owner to edit" do
    admin = admins(:super)
    email_suppression = OpenStruct.new(
      reason: "HardBounce",
      email: admin.email,
      owners: [ admin ]
    )

    mail = AdminMailer.with(
      admin: admins(:ultra),
      email_suppression: email_suppression
    ).new_email_suppression_email

    body = mail.body.to_s
    assert_includes body, "Admin: #{admin.name}"
    assert_includes body, "https://admin.acme.test/admins/#{admin.id}/edit"
    assert_not_includes body, "href='https://admin.acme.test/admins/#{admin.id}'"
  end

  test "new_registration_email" do
    mail = AdminMailer.with(
      admin: admins(:ultra),
      member: members(:john),
    ).new_registration_email

    assert_equal "New registration", mail.subject
    assert_equal [ "info@csa-admin.org" ], mail.to
    assert_equal "admin-member-created", mail.tag
    assert_equal "Acme <info@acme.test>", mail[:from].decoded

    body = mail.body.to_s
    assert_includes body, "Hello Thibaud,"
    assert_includes body, "John Doe"
    assert_includes body, "Access member page"
    assert_includes body, "https://admin.acme.test/members/#{members(:john).id}"
    assert_includes body, "https://admin.acme.test/admins/#{admins(:ultra).id}/edit#notifications"
    assert_includes body, "Manage my notifications"
  end

  test "new_registration_email (existing member)" do
    mail = AdminMailer.with(
      admin: admins(:ultra),
      member: members(:john),
      existing: true
    ).new_registration_email

    assert_equal "New re-registration", mail.subject

    body = mail.body.to_s
    assert_includes body, "Hello Thibaud,"
    assert_includes body, "https://admin.acme.test/members/#{members(:john).id}/member_audits"
  end

  test "new_shop_order_email" do
    order = create_shop_order

    mail = AdminMailer.with(
      admin: admins(:ultra),
      shop_order: order
    ).new_shop_order_email

    assert_equal "New shop order ##{order.id}", mail.subject
    assert_equal [ "info@csa-admin.org" ], mail.to
    assert_equal "admin-shop-order-received", mail.tag
    assert_equal "Acme <info@acme.test>", mail[:from].decoded

    body = mail.body.to_s
    assert_includes body, "Hello Thibaud,"
    assert_includes body, "A new shop order has been received."
    assert_includes body, "<strong>Member:</strong> Jane Doe"
    assert_includes body, "<strong>Delivery date:</strong> Thursday 4 April 2024"
    assert_match(/<strong>Total amount:<\/strong> CHF(?:&nbsp;|\u00A0)6\.00/, body)
    assert_includes body, "Access shop order page"
    assert_includes body, "https://admin.acme.test/shop_orders/#{order.id}"
    assert_not_includes body, shop_products(:oil).name
    assert_includes body, "https://admin.acme.test/admins/#{admins(:ultra).id}/edit#notifications"
    assert_includes body, "Manage my notifications"
  end

  test "memberships_renewal_pending_email" do
    mail = AdminMailer.with(
      admin: admins(:ultra),
      pending_memberships: [ memberships(:john), memberships(:jane) ],
      opened_memberships: [ memberships(:jane) ],
      pending_action_url: "https://admin.example.com/memberships/pending",
      opened_action_url: "https://admin.example.com/memberships/opened",
      action_url: "https://admin.example.com/memberships"
    ).memberships_renewal_pending_email

    assert_equal "⚠️ Membership renewals pending", mail.subject
    assert_equal [ "info@csa-admin.org" ], mail.to
    assert_equal "admin-memberships-renewal-pending", mail.tag
    assert_equal "Acme <info@acme.test>", mail[:from].decoded

    body = mail.body.to_s
    assert_includes body, "Hello Thibaud,"
    assert_includes body, "Memberships not yet renewed or canceled:"
    assert_includes body, "href=\"https://admin.example.com/memberships/pending\">2</a>"
    assert_includes body, "Open renewal requests not yet finalized:"
    assert_includes body, "href=\"https://admin.example.com/memberships/opened\">1</a>"
    assert_includes body, "href=\"https://admin.acme.test/handbook/membership_renewal\""
    assert_includes body, "Access memberships"
    assert_includes body, "https://admin.example.com/memberships"
    assert_includes body, "https://admin.acme.test/admins/#{admins(:ultra).id}/edit#notifications"
    assert_includes body, "Manage my notifications"
  end

  test "memberships_renewal_pending_email_pending_only" do
    mail = AdminMailer.with(
      admin: admins(:ultra),
      pending_memberships: [ memberships(:john), memberships(:jane) ],
      opened_memberships: [],
      pending_action_url: "https://admin.example.com/memberships/pending",
      opened_action_url: "https://admin.example.com/memberships/opened",
      action_url: "https://admin.example.com/memberships"
    ).memberships_renewal_pending_email

    assert_equal "⚠️ Membership renewals pending", mail.subject
    assert_includes mail.body.to_s, "Memberships not yet renewed or canceled:"
    assert_includes mail.body.to_s, "href=\"https://admin.example.com/memberships/pending\">2</a>"
    assert_not_includes mail.body.to_s, "Open renewal requests not yet finalized:"
    assert_not_includes mail.body.to_s, "https://admin.example.com/memberships/opened"
  end

  test "memberships_renewal_pending_email_opened_only" do
    mail = AdminMailer.with(
      admin: admins(:ultra),
      pending_memberships: [],
      opened_memberships: [ memberships(:john), memberships(:jane) ],
      pending_action_url: "https://admin.example.com/memberships/pending",
      opened_action_url: "https://admin.example.com/memberships/opened",
      action_url: "https://admin.example.com/memberships"
    ).memberships_renewal_pending_email

    assert_equal "⚠️ Membership renewals pending", mail.subject
    assert_not_includes mail.body.to_s, "Memberships not yet renewed or canceled:"
    assert_not_includes mail.body.to_s, "https://admin.example.com/memberships/pending"
    assert_includes mail.body.to_s, "Open renewal requests not yet finalized:"
    assert_includes mail.body.to_s, "href=\"https://admin.example.com/memberships/opened\">2</a>"
  end

  test "membership_trial_cancelation_email" do
    travel_to "2024-01-01"
    org(trial_baskets_count: 2)
    membership = memberships(:jane)
    membership.update_baskets_counts!
    membership.cancel_trial!(renewal_note: "Not the right fit for us", renewal_annual_fee: true)

    mail = AdminMailer.with(
      admin: admins(:ultra),
      member: membership.member,
      membership: membership
    ).membership_trial_cancelation_email

    assert_equal "Trial membership canceled", mail.subject
    assert_equal [ "info@csa-admin.org" ], mail.to
    assert_equal "admin-membership-trial-cancelation", mail.tag
    assert_equal "Acme <info@acme.test>", mail[:from].decoded

    body = mail.body.to_s
    assert_includes body, "Hello Thibaud,"
    assert_includes body, "Jane Doe"
    assert_includes body, "canceled their trial membership"
    assert_includes body, "11 April 2024"
    assert_includes body, "Member's note:"
    assert_includes body, "Not the right fit for us"
    assert_includes body, "continue paying the annual fee"
    assert_includes body, "Access membership page"
    assert_includes body, "https://admin.acme.test/memberships/#{membership.id}"
    assert_includes body, "https://admin.acme.test/admins/#{admins(:ultra).id}/edit#notifications"
    assert_includes body, "Manage my notifications"
  end

  test "demo_registration_notification_email" do
    admin = Admin.new(
      name: "Alice Johnson",
      language: "en",
      email: "alice@example.com")

    with_env("ULTRA_ADMIN_EMAIL" => "info@csa-admin.org") do
      Tenant.stub(:demo?, true) do
        mail = AdminMailer.with(
          admin: admin,
          message: "Green Valley CSA",
          tenant: "demo-en"
        ).demo_registration_notification_email

        assert_equal "[Demo] New registration: Alice Johnson (alice@example.com)", mail.subject
        assert_equal [ "info@csa-admin.org" ], mail.to
        assert_equal "admin-demo-registration-notification", mail[:tag].to_s

        body = mail.body.to_s
        assert_includes body, "Alice Johnson"
        assert_includes body, "alice@example.com"
        assert_includes body, "Green Valley CSA"
        assert_includes body, "demo-en"
      end
    end
  end

  test "demo_registration_notification_email includes page visit summary" do
    admin = Admin.create!(
      name: "Visited Demo",
      language: "en",
      email: "visited@example.com",
      permission: permissions(:super_admin))
    session = Session.create!(
      admin: admin,
      email: admin.email,
      remote_addr: "127.0.0.1",
      user_agent: "Test Browser")
    Demo::PageVisit.create!(
      admin: admin,
      session: session,
      path: "/",
      controller_name: "dashboard",
      action_name: "index",
      page_key: "dashboard#index",
      status: 200)
    Demo::PageVisit.create!(
      admin: admin,
      session: session,
      path: "/members",
      controller_name: "members",
      action_name: "index",
      page_key: "members#index",
      status: 200)
    Demo::PageVisit.create!(
      admin: admin,
      session: session,
      path: "/admins",
      controller_name: "admins",
      action_name: "index",
      page_key: "admins#index",
      status: 200)

    with_env("ULTRA_ADMIN_EMAIL" => "info@csa-admin.org") do
      Tenant.stub(:demo?, true) do
        mail = AdminMailer.with(
          admin: admin,
          message: "Green Valley CSA",
          tenant: "demo-en"
        ).demo_registration_notification_email

        body = mail.body.to_s
        assert_includes body, "Green Valley CSA"
        assert_includes body, "Page visits:</strong> 2"
        assert_includes body, "Distinct pages:</strong> 2"
        assert_includes body, "members#index"
        assert_includes body, "admins#index"
        assert_not_includes body, "dashboard#index"
      end
    end
  end

  test "demo_registration_notification_email without message" do
    admin = Admin.new(
      name: "Bob Smith",
      language: "en",
      email: "bob@example.com")

    with_env("ULTRA_ADMIN_EMAIL" => "info@csa-admin.org") do
      Tenant.stub(:demo?, true) do
        mail = AdminMailer.with(
          admin: admin,
          message: nil,
          tenant: "demo-en"
        ).demo_registration_notification_email

        body = mail.body.to_s
        assert_includes body, "Bob Smith"
        assert_includes body, "bob@example.com"
        assert_not_includes body, "Message:"
      end
    end
  end

  test "demo_follow_up_email" do
    admin = Admin.new(
      name: "Alice",
      language: "en",
      email: "alice@example.com")

    Tenant.stub(:demo?, true) do
      mail = AdminMailer.with(
        admin: admin,
        setup_handbook_url: "https://admin.csa-admin.org/handbook/setup"
      ).demo_follow_up_email

      assert_equal "How's it going with the demo?", mail.subject
      assert_equal [ "alice@example.com" ], mail.to
      assert_equal "admin-demo-follow-up", mail[:tag].to_s

      body = mail.body.to_s
      assert_includes body, "Hello Alice,"
      assert_includes body, "I hope the demo was useful, and that it gave you a clear overview of CSA Admin's features."
      assert_includes body, "just reply to this email"
      assert_includes body, "https://admin.csa-admin.org/handbook/setup"
      assert_not_includes body, ">Setup</a>"
      assert_not_includes body, "resets weekly"
      assert_match %r{<p class="closing">\+\+\n<br />Thibaud</p>}, body
    end
  end

  test "demo mailer previews" do
    I18n.locale = :en
    preview = AdminMailerPreview.new

    invitation = preview.demo_invitation_email
    assert_equal "Invitation to the CSA Admin demo", invitation.subject
    assert_includes invitation.body.to_s, "Welcome to the demo!"

    follow_up = preview.demo_follow_up_email
    assert_equal "How's it going with the demo?", follow_up.subject
    assert_includes follow_up.body.to_s, "a clear overview of CSA Admin's features"
    assert_includes follow_up.body.to_s, "just reply to this email"
    assert_includes follow_up.body.to_s, "https://admin.example.com/handbook/setup"

    registration = preview.demo_registration_notification_email
    assert_includes registration.subject, "[Demo] New registration:"
    assert_includes registration.body.to_s, "Green Valley CSA, about 80 members."

    notification = preview.demo_follow_up_notification_email
    assert_includes notification.subject, "[Demo] Follow-up sent:"
  end

  test "demo_follow_up_notification_email" do
    admin = Admin.new(
      name: "Alice Johnson",
      language: "en",
      email: "alice@example.com")

    with_env("ULTRA_ADMIN_EMAIL" => "info@csa-admin.org") do
      Tenant.stub(:demo?, true) do
        mail = AdminMailer.with(
          admin: admin,
          tenant: "demo-en"
        ).demo_follow_up_notification_email

        assert_equal "[Demo] Follow-up sent: Alice Johnson (alice@example.com)", mail.subject
        assert_equal [ "info@csa-admin.org" ], mail.to
        assert_equal "admin-demo-follow-up-notification", mail[:tag].to_s

        body = mail.body.to_s
        assert_includes body, "Alice Johnson"
        assert_includes body, "alice@example.com"
        assert_includes body, "demo-en"
      end
    end
  end

  test "membership_trial_cancelation_email without note and annual fee" do
    travel_to "2024-01-01"
    org(trial_baskets_count: 2)
    membership = memberships(:jane)
    membership.update_baskets_counts!
    membership.cancel_trial!

    mail = AdminMailer.with(
      admin: admins(:ultra),
      member: membership.member,
      membership: membership
    ).membership_trial_cancelation_email

    assert_equal "Trial membership canceled", mail.subject

    body = mail.body.to_s
    assert_includes body, "Jane Doe"
    assert_includes body, "The member did not provide a note."
    assert_not_includes body, "Member's note:"
    assert_not_includes body, "continue paying the annual fee"
  end

  test "member_card_expiring_email preview" do
    I18n.locale = :en
    mail = AdminMailerPreview.new.member_card_expiring_email

    assert_equal [ "admin@csa-admin.org" ], mail.to
    assert_equal "Reduction cards expiring", mail.subject
    assert_equal "admin-member-card-expiring", mail.tag

    body = mail.body.to_s
    assert_includes body, "Hello John,"
    assert_includes body, "These reduction cards expire soon."
    assert_includes body, "https://admin.acme.test/members/2"
    assert_includes body, "Martha"
    assert_includes body, "Jane"
    assert_includes body, "CarteCulture, 31 July 2026"
    assert_includes body, "CarteCulture, 15 August 2026"
  end
end
