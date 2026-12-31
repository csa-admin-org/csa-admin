# frozen_string_literal: true

require "test_helper"

class NewslettersControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "admin.acme.test"
    travel_to "2024-01-01"
  end

  test "show lists late-audience members and delivers manually on click" do
    newsletter = create_newsletter(
      audience: "member_state::inactive",
      template: newsletter_templates(:simple),
      blocks_attributes: {
        "0" => { block_id: "main", content_en: "Hello {{ member.name }}" }
      })
    perform_enqueued_jobs { newsletter.send! }

    travel_to "2024-01-05"
    late_member = create_member(name: "Alice Late", emails: "alice@late.com").tap(&:deactivate!)

    login admins(:super)
    get newsletter_path(newsletter)

    assert_response :success
    assert_select ".mail-recipient-title", text: "alice@late.com"
    assert_select "a[href=?]", member_path(late_member), text: "Alice Late"
    assert_select "form[action=?] input[name='member_id'][value=?]",
      deliver_missing_member_newsletter_path(newsletter),
      late_member.id.to_s

    assert_difference -> { ActionMailer::Base.deliveries.count }, 1 do
      perform_enqueued_jobs do
        post deliver_missing_member_newsletter_path(newsletter),
          params: { member_id: late_member.id }
      end
    end

    assert_redirected_to newsletter_path(newsletter)
    assert_equal I18n.t("active_admin.resources.mail_delivery.flash.notice"), flash[:notice]
    assert_equal %w[alice@late.com], ActionMailer::Base.deliveries.last.to
    assert_includes ActionMailer::Base.deliveries.last.html_part.body.to_s, "Hello Alice Late"

    get newsletter_path(newsletter)
    assert_response :success
    assert_select ".mail-recipient-title", text: "alice@late.com", count: 0
    assert_select ".missing-data", text: I18n.t("active_admin.resource.show.missing_deliveries_no_emails")

    # Stale tab / duplicate submit redirects with alert and does not send again
    assert_no_difference -> { newsletter.mail_deliveries.count } do
      assert_no_difference -> { ActionMailer::Base.deliveries.count } do
        perform_enqueued_jobs do
          post deliver_missing_member_newsletter_path(newsletter),
            params: { member_id: late_member.id }
        end
      end
    end
    assert_redirected_to newsletter_path(newsletter)
    assert_equal I18n.t("active_admin.resources.newsletter.flash.deliver_missing_member_alert"), flash[:alert]
  end

  test "show hides send button for read-only admin" do
    newsletter = create_newsletter(
      audience: "member_state::inactive",
      template: newsletter_templates(:simple),
      blocks_attributes: {
        "0" => { block_id: "main", content_en: "Hello {{ member.name }}" }
      })
    perform_enqueued_jobs { newsletter.send! }

    create_member(name: "Alice Late", emails: "alice@late.com").tap(&:deactivate!)

    login admins(:external)
    get newsletter_path(newsletter)

    assert_response :success
    assert_select ".mail-recipient-title", text: "alice@late.com"
    assert_select "form[action=?]", deliver_missing_member_newsletter_path(newsletter), count: 0
  end

  test "show lists both existing missing emails and late-audience members" do
    newsletter = create_newsletter(
      audience: "member_state::active",
      template: newsletter_templates(:simple),
      blocks_attributes: {
        "0" => { block_id: "main", content_en: "Hello {{ member.name }}" }
      })
    perform_enqueued_jobs { newsletter.send! }

    members(:john).update!(emails: "john@doe.com, john@new.com")
    late_member = create_member(state: "active", name: "Bob Late", emails: "bob@late.com")

    login admins(:super)
    get newsletter_path(newsletter)

    assert_response :success
    john_delivery = newsletter.mail_deliveries.find_by!(member: members(:john))
    assert_select ".mail-recipient-title a[href=?]", mail_delivery_path(john_delivery), text: "john@new.com"
    assert_select ".mail-recipient-title", text: "bob@late.com"
    assert_select "form[action=?] input[name='member_id'][value=?]",
      deliver_missing_member_newsletter_path(newsletter),
      late_member.id.to_s
  end
end
