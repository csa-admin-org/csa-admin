# frozen_string_literal: true

require "test_helper"

class MailPreviewsControllerTest < ActionDispatch::IntegrationTest
  setup do
    travel_to "2024-01-01"
    host! "admin.acme.test"
  end

  test "mail template preview is forbidden for read-only admin" do
    login admins(:external)

    post preview_mail_templates_path, params: {
      mail_template: { title: "member_activated", subject_en: "Hello" }
    }

    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]
  end

  test "mail template preview is forbidden for newsletter writer" do
    admins(:external).permission.update!(rights: { newsletter: :write })
    login admins(:external)

    post preview_mail_templates_path, params: {
      mail_template: { title: "member_activated", subject_en: "Hello" }
    }

    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]
  end

  test "mail template preview is allowed for superadmin" do
    mail_templates(:member_activated)
    login admins(:super)

    post preview_mail_templates_path, params: {
      mail_template: { title: "member_activated", subject_en: "Hello {{ member.name }}" }
    }

    assert_response :success
    assert_includes response.parsed_body.dig("previews", "en"), "Hello Jane Doe"
  end

  test "newsletter preview is forbidden for read-only admin" do
    login admins(:external)

    post preview_newsletters_path, params: {
      newsletter: {
        newsletter_template_id: newsletter_templates(:simple).id,
        subject_en: "Hello"
      }
    }

    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]
  end

  test "newsletter preview is allowed for newsletter writer" do
    admins(:external).permission.update!(rights: { newsletter: :write })
    login admins(:external)

    post preview_newsletters_path, params: {
      newsletter: {
        newsletter_template_id: newsletter_templates(:simple).id,
        subject_en: "Hello {{ member.name }}"
      }
    }

    assert_response :success
    assert_includes response.parsed_body.dig("previews", "en"), "Hello Jane Doe"
  end

  test "newsletter template preview is forbidden for read-only admin" do
    login admins(:external)

    post preview_newsletter_templates_path, params: {
      newsletter_template: {
        title_en: "Test",
        content_en: "Hello {{ member.name }}"
      }
    }

    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]
  end

  test "newsletter template preview is allowed for newsletter writer" do
    admins(:external).permission.update!(rights: { newsletter: :write })
    login admins(:external)

    post preview_newsletter_templates_path, params: {
      newsletter_template: {
        title_en: "Test",
        content_en: "Hello {{ member.name }}"
      }
    }

    assert_response :success
    assert_includes response.parsed_body.dig("previews", "en"), "Hello Jane Doe"
  end

  private

  def login(admin)
    session = Session.create!(
      admin_email: admin.email,
      remote_addr: "127.0.0.1",
      user_agent: "Test Browser")
    get "/sessions/#{session.generate_token_for(:redeem)}"
  end
end
