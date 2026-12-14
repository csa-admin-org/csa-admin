# frozen_string_literal: true

require "application_system_test_case"

class MailTemplatesTest < ApplicationSystemTestCase
  def iframe(id = "mail_preview_en")
    src = page.find("iframe##{id}")[:srcdoc]
    Capybara::Node::Simple.new(src)
  end

  test "hide shop depot activation template when shop feature is disabled" do
    mail_templates(:member_shop_depot_activated)
    org(features: [])

    sign_in admins(:super)
    visit mail_templates_path

    assert_no_text "Shop access activated"
  end

  test "show shop depot activation template when shop feature is enabled" do
    mail_templates(:member_shop_depot_activated)
    org(features: [ :shop ])

    sign_in admins(:super)
    visit mail_templates_path

    assert_text "Shop access activated"
  end

  test "modify and preview" do
    travel_to "2024-01-01"
    mail_template = mail_templates(:member_activated)

    sign_in admins(:super)

    visit mail_template_path(mail_template)
    click_link "Edit"

    check "Send"
    fill_in "Subject", with: "Welcome {{ member.name }}!!"
    fill_in "Content", with: "<p>Basket: {{ membership.basket_size.name }}</p>"

    assert_difference "Audit.count", 1 do
      click_button "Update Automatic email"
    end

    assert_selector "h1.admin-page-title", text: "Member activated"
    assert_text "Send Yes"

    assert iframe.has_selector?("h1", text: "Welcome Jane Doe!!")
    assert iframe.has_selector?("p", text: "Basket: Medium basket")
    assert_equal "allow-scripts allow-popups allow-popups-to-escape-sandbox",
      page.find("iframe#mail_preview_en")[:sandbox]
  end

  test "shows bank connection warning pane on invoice_overdue_notice show and edit when failing" do
    template = mail_templates(:invoice_overdue_notice)
    template.update!(active: true)
    BankConnection.delete_all
    connection = BankConnection.create!(
      provider: "mock",
      active: true,
      state: "ready",
      health_status: "healthy",
      credentials: { password: "secret" })

    sign_in admins(:super)

    # Hidden when bank connection is healthy
    visit mail_template_path(template)
    assert_no_selector ".admin-warning-pane"

    visit edit_mail_template_path(template)
    assert_no_selector ".admin-warning-pane"

    # Shown on show and edit when bank connection is failing, while Send stays enabled
    connection.mark_error!(StandardError.new("bank error"), operation_kind: "payment_import")

    visit mail_template_path(template)
    assert_selector ".admin-warning-pane", text: "Overdue notices are temporarily paused"
    assert_selector ".admin-warning-pane a[href='/settings#bank_connection']"
    assert_text "Send Yes"

    visit edit_mail_template_path(template)
    assert_selector ".admin-warning-pane", text: "Overdue notices are temporarily paused"
    assert_selector ".admin-warning-pane a[href='/settings#bank_connection']"
    assert_checked_field "Send"

    # Hidden on other mail templates
    visit mail_template_path(mail_templates(:invoice_created))
    assert_no_selector ".admin-warning-pane"

    # Hidden when invoice_overdue_notice itself is turned off
    template.update!(active: false)
    visit mail_template_path(template)
    assert_no_selector ".admin-warning-pane"

    visit edit_mail_template_path(template)
    assert_no_selector ".admin-warning-pane"
  end
end
