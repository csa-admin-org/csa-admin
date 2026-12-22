# frozen_string_literal: true

require "test_helper"

class MemberMailerTest < ActionMailer::TestCase
  test "activated_email" do
    travel_to "2024-01-01"
    template = mail_templates(:member_activated)
    membership = memberships(:jane)

    mail = MemberMailer.with(
      template: template,
      member: membership.member,
    ).activated_email

    assert_equal "Welcome!", mail.subject
    assert_equal [ "jane@doe.com" ], mail.to
    assert_equal "member-activated", mail.tag
    assert_equal "Acme <info@acme.test>", mail[:from].decoded
    assert_equal "outbound", mail[:message_stream].to_s

    body = mail.body.to_s
    assert_includes body, "<strong>Depot:</strong> Bakery"
    assert_includes body, "<strong>Basket size:</strong> Large"
    assert_includes body, "<strong>Complements:</strong> Bread"
    assert_includes body, "Access my member page"
    assert_includes body, "https://members.acme.test"
    refute_includes body, "Sign SEPA mandate"
    refute_includes body, "href=\"\""
  end

  test "shop_depot_activated_email" do
    travel_to "2024-01-01"
    template = mail_templates(:member_shop_depot_activated)
    member = members(:mary)
    member.update_columns(shop_depot_id: depots(:farm).id)

    mail = MemberMailer.with(
      template: template,
      member: member
    ).shop_depot_activated_email

    assert_equal "Your shop access is active!", mail.subject
    assert_equal [ "mary@doe.com" ], mail.to
    assert_equal "member-shop-depot-activated", mail.tag
    assert_equal "Acme <info@acme.test>", mail[:from].decoded
    assert_equal "outbound", mail[:message_stream].to_s

    body = mail.body.to_s
    assert_includes body, "Your shop access is now active."
    assert_includes body, "<strong>Pickup depot:</strong> Our farm"
    assert_includes body, "Access my member page"
    assert_includes body, "https://members.acme.test"
  end

  test "validated_email" do
    template = mail_templates(:member_validated)
    member = members(:john)

    mail = MemberMailer.with(
      template: template,
      member: member
    ).validated_email

    assert_equal "Registration validated!", mail.subject
    assert_equal [ "john@doe.com" ], mail.to
    assert_equal "member-validated", mail.tag
    assert_equal "Acme <info@acme.test>", mail[:from].decoded
    assert_equal "outbound", mail[:message_stream].to_s

    body = mail.body.to_s
    refute_includes body, "Waiting list position:"
    assert_includes body, "Access my member page"
    assert_includes body, "https://members.acme.test"
    refute_includes body, "Sign SEPA mandate"
    refute_includes body, "href=\"\""
  end

  test "validated_email includes waiting list position for waiting member" do
    template = mail_templates(:member_validated)
    member = members(:aria)

    mail = MemberMailer.with(
      template: template,
      member: member
    ).validated_email

    assert_includes mail.body.to_s, "Waiting list position: <strong>1</strong>"
  end

  test "validated_email includes waiting list position for active shop-depot member on waiting list" do
    travel_to "2024-05-01"
    org(features: Current.org.features | [ :shop ])
    template = mail_templates(:member_validated)
    member = members(:mary)
    member.update!(shop_depot: depots(:farm))
    assert MemberRegistration.new(member, {
      waiting_basket_size_id: basket_sizes(:small).id,
      waiting_depot_id: depots(:bakery).id,
      waiting_delivery_cycle_id: delivery_cycles(:thursdays).id,
      waiting_billing_year_division: 1
    }).save
    member.reload.validate!(admins(:super), send_email: false)
    member.reload

    mail = MemberMailer.with(
      template: template,
      member: member
    ).validated_email

    assert_includes mail.body.to_s, "Waiting list position: <strong>2</strong>"
  end

  test "activated_email escapes a hostile member name" do
    travel_to "2024-01-01"
    template = mail_templates(:member_activated)
    template.update!(content: "<p>Hello {{ member.name }}</p>")
    membership = memberships(:jane)
    membership.member.update_column(:name, %{Jane <img src=x onerror=alert(1)>})

    mail = MemberMailer.with(
      template: template,
      member: membership.member
    ).activated_email

    body = mail.body.to_s
    refute_includes body, "<img src=x"
    assert_includes body, "Hello Jane &lt;img src=x onerror=alert(1)&gt;"
  end

  test "activated_email renders Active Storage image attachments with public URLs alongside Liquid" do
    travel_to "2024-01-01"
    blob = ActiveStorage::Blob.create_and_upload!(
      io: file_fixture("logo.png").open,
      filename: "farm-photo.png",
      content_type: "image/png"
    )
    template = mail_templates(:member_activated)
    template.update!(
      content_en: <<~HTML
        <p>Hello {{ member.name }},</p>
        <p><a href="{{ member.page_url }}">My account</a></p>
        <action-text-attachment sgid="#{blob.attachable_sgid}" content-type="image/png" alt="Farm photo" width="300"></action-text-attachment>
        {% if member.name %}
          {% button member.page_url %}
            Access page
          {% endbutton %}
        {% endif %}
      HTML
    )

    mail = MemberMailer.with(
      template: template.reload,
      member: memberships(:jane).member
    ).activated_email

    body = mail.body.to_s
    assert_includes body, "Hello Jane Doe,"
    assert_includes body, 'href="https://members.acme.test"'
    assert_includes body, "Access page"
    assert_includes body, 'alt="Farm photo"'
    assert_match %r{<img[^>]+src="https://members\.acme\.test/rails/active_storage/representations/redirect/[^"]+/farm-photo\.png"}, body
    assert_no_match(/<action-text-attachment/i, body)

    preview = template.mail_preview(:en)
    assert_match %r{https://members\.acme\.test/rails/active_storage/representations/redirect/[^"]+/farm-photo\.png}, preview
    assert_no_match(/<action-text-attachment/i, preview)
  end
end
