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

    assert_selector 'lexxy-editor[preset="mail_template"]'
    assert_selector 'lexxy-editor[preset="mail_template"] lexxy-prompt[trigger="/"]', count: 2
    assert_selector "details.mail-preview-data"

    check "Send"
    fill_in "Subject", with: "Welcome {{ member.name }}!!"

    assert_difference "Audit.count", 1 do
      click_button "Update Automatic email"
    end

    assert_selector "h1.admin-page-title", text: "Member activated"
    assert_text "Send Yes"

    assert iframe.has_selector?("h1", text: "Welcome Jane Doe!!")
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

    # Hidden when bank connection is healthy and badge shows Yes
    visit mail_templates_path(scope: :billing)
    within("tr", text: "Invoice overdue notice") do
      assert_selector ".status-tag", text: "Yes"
    end

    visit mail_template_path(template)
    assert_no_selector ".admin-warning-pane"
    assert_text "Send Yes"

    visit edit_mail_template_path(template)
    assert_no_selector ".admin-warning-pane"
    assert_checked_field "Send"

    # Shown on show and edit when bank connection is failing; badge shows No while checkbox stays checked
    connection.mark_error!(StandardError.new("bank error"), operation_kind: "payment_import")

    visit mail_templates_path(scope: :billing)
    within("tr", text: "Invoice overdue notice") do
      assert_selector ".status-tag", text: "No"
    end

    visit mail_template_path(template)
    assert_selector ".admin-warning-pane", text: "Overdue notices are temporarily paused"
    assert_selector ".admin-warning-pane a[href='/settings#bank_connection']"
    assert_text "Send No"

    visit edit_mail_template_path(template)
    assert_selector ".admin-warning-pane", text: "Overdue notices are temporarily paused"
    assert_selector ".admin-warning-pane a[href='/settings#bank_connection']"
    assert_checked_field "Send"

    # Saving the form while paused preserves the stored active setting
    click_button "Update Automatic email"
    assert template.reload[:active]
    assert_text "Send No"

    visit edit_mail_template_path(template)
    assert_checked_field "Send"

    # Hidden on other mail templates
    visit mail_template_path(mail_templates(:invoice_created))
    assert_no_selector ".admin-warning-pane"

    # Hidden when invoice_overdue_notice itself is turned off, and checkbox remains editable
    template.update!(active: false)
    visit mail_template_path(template)
    assert_no_selector ".admin-warning-pane"
    assert_text "Send No"

    visit edit_mail_template_path(template)
    assert_no_selector ".admin-warning-pane"
    assert_unchecked_field "Send", disabled: false
  end

  test "shows missing bank connection warning pane and No badge when no connection or not ready" do
    template = mail_templates(:invoice_overdue_notice)
    template.update!(active: true)
    BankConnection.delete_all

    sign_in admins(:super)

    # No bank connection at all
    visit mail_templates_path(scope: :billing)
    within("tr", text: "Invoice overdue notice") do
      assert_selector ".status-tag", text: "No"
    end

    visit mail_template_path(template)
    assert_selector ".admin-warning-pane", text: "Overdue notices are disabled because no bank connection is active"
    assert_selector ".admin-warning-pane a[href='/settings#bank_connection']"
    assert_text "Send No"

    visit edit_mail_template_path(template)
    assert_selector ".admin-warning-pane", text: "Overdue notices are disabled because no bank connection is active"
    assert_selector ".admin-warning-pane a[href='/settings#bank_connection']"
    assert_field "Send", disabled: true

    # Existing bank connection that is not activated/ready yet
    BankConnection.create!(
      provider: "ebics",
      active: false,
      state: "waiting_for_bank",
      health_status: "unknown",
      credentials: {})

    visit mail_templates_path(scope: :billing)
    within("tr", text: "Invoice overdue notice") do
      assert_selector ".status-tag", text: "No"
    end

    visit mail_template_path(template)
    assert_selector ".admin-warning-pane", text: "Overdue notices are disabled because no bank connection is active"
    assert_selector ".admin-warning-pane a[href='/settings#bank_connection']"
    assert_text "Send No"

    visit edit_mail_template_path(template)
    assert_selector ".admin-warning-pane", text: "Overdue notices are disabled because no bank connection is active"
    assert_selector ".admin-warning-pane a[href='/settings#bank_connection']"
    assert_field "Send", disabled: true
  end
end
