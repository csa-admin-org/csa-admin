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
end
