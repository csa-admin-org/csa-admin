# frozen_string_literal: true

require "test_helper"

class Support::InboundTest < ActiveSupport::TestCase
  CASES = YAML.safe_load(
    Rails.root.join("test/fixtures/files/support/inbound.yml").read).freeze
  INGESTION_CASES = %w[apple_mail cite_fr html_only text_only attachment_only].freeze

  def ingest(payload)
    Support::InboundJob.new.perform(payload)
  end

  def operator_env
    {
      "ULTRA_ADMIN_EMAIL" => "info@csa-admin.org",
      "SUPPORT_EMAIL" => "support@csa-admin.org"
    }
  end

  def load_case(name)
    spec = CASES.fetch(name.to_s).deep_dup
    email = admins(:external).email
    walk = ->(value) {
      case value
      when String then value.gsub("ADMIN_EMAIL", email)
      when Array then value.map { |item| walk.call(item) }
      when Hash then value.transform_values { |item| walk.call(item) }
      else value
      end
    }
    walk.call(spec)
  end

  def payload_for(spec, extras = {})
    {
      "From" => extras["From"],
      "To" => extras["To"],
      "Subject" => extras["Subject"] || "Re: Help",
      "TextBody" => spec["text"],
      "HtmlBody" => spec["html"],
      "Attachments" => spec["attachments"],
      "MessageID" => extras["MessageID"],
      "Headers" => extras["Headers"]
    }.compact
  end

  def parsed(name)
    Support::Inbound.parse(payload_for(load_case(name)))
  end

  CASES.each_key do |name|
    test "parses #{name}" do
      spec = load_case(name)
      inbound = parsed(name)
      expected = spec.fetch("expect")

      if expected["original_from"]
        assert_equal expected["original_from"], inbound.original_from
      else
        assert_nil inbound.original_from
      end
      if expected["reply"].present?
        assert_includes inbound.reply.body.to_s, expected["reply"]
        assert_not_includes inbound.reply.body.to_s, expected["original"].to_s
      else
        assert inbound.reply.blank?
      end
      if expected["original"].present?
        assert_includes inbound.original.body.to_s, expected["original"]
        assert_not_includes inbound.original.body.to_s, expected["reply"].to_s
        assert inbound.hops.any?
      else
        assert inbound.original.blank?
        assert_empty inbound.hops
      end
    end
  end

  INGESTION_CASES.each do |name|
    test "converts #{name}" do
      spec = load_case(name)
      expected = spec.fetch("expect")

      with_env(operator_env) do
        ingest(payload_for(spec,
          "To" => "ticket-acme@support.csa-admin.org",
          "From" => "support+high@csa-admin.org",
          "Subject" => "Re: Help",
          "MessageID" => "convert-#{name}",
          "Headers" => [ {
            "Name" => "Message-ID",
            "Value" => "<convert-#{name}@mail>"
          } ]))
      end

      if spec["attachments"].present? && expected["reply"].blank? && expected["original"].blank?
        ticket = Support::Ticket.order(:id).last
        assert ticket
        assert_equal 1, ticket.messages.count
        assert_equal 1, ticket.messages.first.attachments.count
        return
      end

      ticket = Support::Ticket.order(:id).last
      assert ticket
      if expected["original"].present?
        original, reply = ticket.messages.order(:id).to_a
        assert_equal "admin", original.author
        assert_includes original.body, expected["original"]
        assert_not_includes original.body, expected["reply"]
        if expected["original_from"] == admins(:external).email
          assert_equal admins(:external), ticket.admin
          assert_equal admins(:external), original.admin
        end
        if expected["reply"].present?
          assert_equal "support", reply.author
          assert_includes reply.body, expected["reply"]
          assert_not_includes reply.body, expected["original"]
          assert_equal "<convert-#{name}@mail>", reply.rfc_message_id
          if name == "apple_mail"
            assert reply.wrap?
            assert_not original.wrap?
            assert_equal [ admins(:external).email ], ticket.wrap_emails_for(reply)
          end
        end
      elsif expected["reply"].present?
        assert_equal 1, ticket.messages.count
        assert_includes ticket.messages.first.body, expected["reply"]
      end
    end

    test "replies #{name}" do
      spec = load_case(name)
      expected = spec.fetch("expect")
      ticket = Support::Ticket.create!(
        priority: :normal,
        subject: "Help",
        content: "Opening",
        admin: admins(:external))

      with_env(operator_env) do
        ingest(payload_for(spec,
          "To" => ticket.inbound_email,
          "From" => admins(:external).email,
          "MessageID" => "reply-#{name}",
          "Headers" => [ {
            "Name" => "Message-ID",
            "Value" => "<reply-#{name}@mail>"
          } ]))
      end

      message = ticket.messages.order(:id).last
      if spec["attachments"].present? && expected["reply"].blank?
        assert_equal 1, message.attachments.count
        return
      end

      assert_equal "admin", message.author
      assert_equal admins(:external), message.admin
      assert_equal "<reply-#{name}@mail>", message.rfc_message_id
      if expected["reply"].present?
        assert_includes message.body, expected["reply"]
        assert_not_includes message.body, expected["original"].to_s
      end
    end
  end

  test "raises when a convert sender is not allowlisted and imports after it is added" do
    payload = {
      "To" => "ticket-acme@support.csa-admin.org",
      "From" => "stranger@example.com",
      "TextBody" => "Please help\n\nOn Monday, Jane Doe <#{admins(:external).email}> wrote:\nHello",
      "MessageID" => "convert-denied"
    }

    with_env(operator_env) do
      assert_no_difference [ "Support::Ticket.count", "Support::Message.count" ] do
        error = assert_raises(Support::Inbound::RejectedSender) { ingest(payload) }
        assert_includes error.message, "example.com"
        assert_not_includes error.message, "stranger@"
      end
    end

    with_env(operator_env.merge("SUPPORT_EMAIL" => "stranger@example.com")) do
      assert_difference "Support::Ticket.count" => 1 do
        ingest(payload)
      end
    end
  end

  test "raises when a convert original is not an admin and imports after the admin is added" do
    payload = {
      "To" => "ticket-acme@support.csa-admin.org",
      "From" => "support+high@csa-admin.org",
      "TextBody" => "Here is the answer\n\nOn Monday, Pat Lee <pat@example.com> wrote:\nHello",
      "Headers" => [ {
        "Name" => "Message-ID",
        "Value" => "<convert-unmatched@mail>"
      } ]
    }

    with_env(operator_env) do
      assert_no_difference [ "Support::Ticket.count", "Support::Message.count" ] do
        error = assert_raises(Support::Inbound::UnmatchedAdmin) { ingest(payload) }
        assert_includes error.message, "example.com"
        assert_not_includes error.message, "pat@"
      end

      Admin.create!(
        name: "Pat Lee",
        email: "pat@example.com",
        permission: Permission.superadmin)

      assert_difference "Support::Ticket.count" => 1, "Support::Message.count" => 2 do
        ingest(payload)
      end
    end

    ticket = Support::Ticket.order(:id).last
    original = ticket.messages.order(:id).first
    assert_equal "pat@example.com", ticket.admin.email
    assert_equal ticket.admin, original.admin
  end

  test "skips a blank convert" do
    assert_no_difference "Support::Ticket.count" do
      ingest(
        "To" => "ticket-acme@support.csa-admin.org",
        "From" => Admin.ultra_email,
        "TextBody" => "",
        "HtmlBody" => "",
        "MessageID" => "blank-convert")
    end
  end

  test "does not persist an empty cited hop" do
    html = <<~HTML
      <html><body>
        <div>Here is the answer</div>
        <blockquote type="cite">On Monday, Jane Doe &lt;#{admins(:external).email}&gt; wrote:<br><br></blockquote>
        <blockquote type="cite"><div>Hello from the member</div></blockquote>
      </body></html>
    HTML

    with_env(operator_env) do
      assert_difference "Support::Ticket.count" => 1, "Support::Message.count" => 2 do
        ingest(
          "To" => "ticket-acme@support.csa-admin.org",
          "From" => "support+high@csa-admin.org",
          "TextBody" => "",
          "HtmlBody" => html,
          "Headers" => [ {
            "Name" => "Message-ID",
            "Value" => "<convert-empty-hop@mail>"
          } ])
      end
    end

    ticket = Support::Ticket.order(:id).last
    original, reply = ticket.messages.order(:id).to_a
    assert_includes original.body, "Hello from the member"
    assert_not_includes original.body, "On Monday"
    assert_includes reply.body, "Here is the answer"
  end

  test "raises when a ticket sender is unknown and imports after the admin is added" do
    ticket = Support::Ticket.create!(
      priority: :normal, subject: "Help", content: "Opening", admin: admins(:external))
    payload = {
      "To" => ticket.inbound_email,
      "From" => "stranger@example.com",
      "TextBody" => "Hello",
      "MessageID" => "reply-denied"
    }

    assert_no_difference [ "Support::Ticket.count", "Support::Message.count" ] do
      error = assert_raises(Support::Inbound::UnknownSender) { ingest(payload) }
      assert_includes error.message, "example.com"
      assert_not_includes error.message, "stranger@"
    end

    Admin.create!(
      name: "Stranger",
      email: "stranger@example.com",
      permission: Permission.superadmin)

    assert_difference "Support::Message.count", 1 do
      ingest(payload)
    end

    message = ticket.messages.order(:id).last
    assert_equal "admin", message.author
    assert_equal "stranger@example.com", message.admin.email
  end

  test "raises for an unrecognized recipient and imports after it is recognized" do
    ticket = Support::Ticket.create!(
      priority: :normal, subject: "Help", content: "Opening", admin: admins(:external))
    payload = {
      "To" => ticket.inbound_email,
      "From" => admins(:external).email,
      "TextBody" => "Hello",
      "MessageID" => "reply-unrecognized"
    }

    Support::InboundAddress.stub(:parse, nil) do
      assert_no_difference [ "Support::Ticket.count", "Support::Message.count" ] do
        error = assert_raises(Support::Inbound::UnrecognizedAddress) { ingest(payload) }
        assert_includes error.message, "support.csa-admin.org"
        assert_not_includes error.message, Tenant.current
      end
    end

    assert_difference "Support::Message.count", 1 do
      ingest(payload)
    end
  end

  test "does not import a thunderbird signature image" do
    ticket = Support::Ticket.create!(
      priority: :normal, subject: "Help", content: "Opening", admin: admins(:external))
    bytes = file_fixture("logo.png").binread
    html = <<~HTML
      <div>Thanks for the update.</div>
      <div class="moz-signature"><img src="cid:sign@example.test" border="0"></div>
      <div class="moz-cite-prefix">On Monday, CSA Admin wrote:</div>
      <blockquote type="cite"><div>Earlier</div></blockquote>
    HTML

    assert_difference "Support::Message.count", 1 do
      ingest(
        "To" => ticket.inbound_email,
        "From" => admins(:external).email,
        "HtmlBody" => html,
        "TextBody" => "Thanks for the update.",
        "Attachments" => [ {
          "Name" => "logo.jpeg",
          "ContentType" => "image/png",
          "ContentID" => "<sign@example.test>",
          "Content" => Base64.strict_encode64(bytes),
          "ContentLength" => bytes.bytesize
        } ],
        "MessageID" => "moz-signature")
    end

    message = ticket.messages.order(:id).last
    assert_equal 0, message.attachments.count
    assert_includes message.body, "Thanks for the update"
    assert_not_includes message.html.to_s, "moz-signature"
    assert_not_includes message.html.to_s, "cid:"
    assert_not_includes message.body, "Earlier"
  end

  test "address hint uses the domain only" do
    assert_equal "example.com", Support::Inbound.address_hint("pat@example.com")
    assert_equal "example.com", Support::Inbound.address_hint([ nil, "pat@example.com" ])
    assert_equal "missing", Support::Inbound.address_hint(nil)
    assert_equal "unparseable", Support::Inbound.address_hint("not-an-address")
  end

  test "attributes the organization mailbox to the ticket admin" do
    org(email: "info@example-org.test", email_default_from: "contact@acme.test")
    ticket = Support::Ticket.create!(
      priority: :normal, subject: "Help", content: "Opening", admin: admins(:external))

    assert_difference "Support::Message.count", 1 do
      ingest(
        "To" => ticket.inbound_email,
        "From" => "info@example-org.test",
        "TextBody" => "From the CSA mailbox",
        "MessageID" => "inbound-org-email",
        "Headers" => [ { "Name" => "Message-ID", "Value" => "<inbound-org-email@mail>" } ])
    end

    message = ticket.messages.order(:id).last
    assert_equal "admin", message.author
    assert_equal admins(:external), message.admin
    assert_equal "From the CSA mailbox", message.body
  end

  test "attributes the organization default from address to the ticket admin" do
    org(email: "contact@acme.test", email_default_from: "info@example-org.test")
    ticket = Support::Ticket.create!(
      priority: :normal, subject: "Help", content: "Opening", admin: admins(:external))

    assert_difference "Support::Message.count", 1 do
      ingest(
        "To" => ticket.inbound_email,
        "From" => "Info+alias@example-org.test",
        "TextBody" => "From the default sender",
        "MessageID" => "inbound-org-from",
        "Headers" => [ { "Name" => "Message-ID", "Value" => "<inbound-org-from@mail>" } ])
    end

    message = ticket.messages.order(:id).last
    assert_equal "admin", message.author
    assert_equal admins(:external), message.admin
  end

  test "does not invent an admin for the organization mailbox" do
    org(email: "info@example-org.test")
    ticket = Support::Ticket.create!(
      priority: :normal, subject: "Help", content: "Opening")

    assert_no_difference "Support::Message.count" do
      assert_raises Support::Inbound::UnknownSender do
        ingest(
          "To" => ticket.inbound_email,
          "From" => "info@example-org.test",
          "TextBody" => "Hello",
          "MessageID" => "inbound-org-no-admin")
      end
    end
  end

  test "appends a reply from an extra operator address" do
    ticket = Support::Ticket.create!(
      priority: :normal, subject: "Help", content: "Opening", admin: admins(:external))

    with_env(operator_env.merge("SUPPORT_EXTRA_EMAILS" => "thibaud@thibaud.gg")) do
      assert_difference "Support::Message.count", 1 do
        ingest(
          "To" => ticket.inbound_email,
          "From" => "thibaud@thibaud.gg",
          "TextBody" => "Operator follows up",
          "MessageID" => "inbound-extra",
          "Headers" => [ { "Name" => "Message-ID", "Value" => "<inbound-extra@mail>" } ])
      end
    end

    message = ticket.messages.order(:id).last
    assert_equal "support", message.author
    assert_nil message.admin
    assert_equal "Operator follows up", message.body
  end

  test "is idempotent on message id for replies and converts" do
    ticket = Support::Ticket.create!(
      priority: :normal, subject: "Help", content: "Opening", admin: admins(:external))
    reply_payload = {
      "To" => ticket.inbound_email,
      "From" => admins(:external).email,
      "TextBody" => "Once",
      "Headers" => [ { "Name" => "Message-ID", "Value" => "<same@mail>" } ]
    }

    ingest(reply_payload)
    assert_no_difference "Support::Message.count" do
      ingest(reply_payload)
    end

    convert_payload = {
      "To" => "ticket-acme@support.csa-admin.org",
      "From" => Admin.ultra_email,
      "TextBody" => "Once",
      "Headers" => [ { "Name" => "Message-ID", "Value" => "<convert-same@mail>" } ]
    }

    ingest(convert_payload)
    assert_no_difference [ "Support::Ticket.count", "Support::Message.count" ] do
      ingest(convert_payload)
    end
  end

  test "keeps text and normal file attachments while skipping oversize attachments" do
    ticket = Support::Ticket.create!(
      priority: :normal, subject: "Help", content: "Opening", admin: admins(:external))
    pdf = Base64.strict_encode64("fake-pdf")

    ingest(
      "To" => ticket.inbound_email,
      "From" => admins(:external).email,
      "TextBody" => "With files",
      "MessageID" => "inbound-files",
      "Attachments" => [
        {
          "Name" => "note.pdf",
          "ContentType" => "application/pdf",
          "ContentLength" => 8,
          "Content" => pdf
        },
        {
          "Name" => "huge.bin",
          "ContentType" => "application/octet-stream",
          "ContentLength" => HasAttachments::MAXIMUM_SIZE + 1,
          "Content" => Base64.strict_encode64("tiny")
        }
      ])

    message = ticket.messages.order(:id).last
    assert_equal "With files", message.body
    assert_equal [ "note.pdf" ], message.attachments.map { |file| file.file.filename.to_s }
  end

  test "turns cid images into action text attachments" do
    ticket = Support::Ticket.create!(
      priority: :normal, subject: "Help", content: "Opening", admin: admins(:external))
    png = Base64.strict_encode64("fake-png")

    ingest(
      "To" => ticket.inbound_email,
      "From" => admins(:external).email,
      "TextBody" => "See screenshot",
      "HtmlBody" => "<div>See <img src='cid:shot@mail' /></div>",
      "MessageID" => "inbound-cid",
      "Headers" => [ { "Name" => "Message-ID", "Value" => "<inbound-cid@mail>" } ],
      "Attachments" => [ {
        "Name" => "shot.png",
        "ContentType" => "image/png",
        "ContentID" => "shot@mail",
        "ContentLength" => 8,
        "Content" => png
      } ])

    message = ticket.messages.order(:id).last
    assert_equal 0, message.attachments.count
    assert message.html.body.attachments.any?
  end

  test "does not store style, script, or meta text from the mail body" do
    ticket = Support::Ticket.create!(
      priority: :normal, subject: "Help", content: "Opening", admin: admins(:external))
    html = [
      %(<body><meta charset="utf-8">),
      %(<style>body{font-family:Helvetica;font-size:14px}</style>),
      %(<script>drop-this-script</script><div>Hello</div></body>)
    ].join

    ingest(
      "To" => ticket.inbound_email,
      "From" => admins(:external).email,
      "TextBody" => "Hello",
      "HtmlBody" => html,
      "MessageID" => "inbound-head-elements",
      "Headers" => [ { "Name" => "Message-ID", "Value" => "<inbound-head-elements@mail>" } ])

    stored = stored_html(ticket.messages.order(:id).last)

    assert_includes stored, "Hello"
    assert_not_includes stored, "font-family"
    assert_not_includes stored, "Helvetica"
    assert_not_includes stored, "font-size"
    assert_not_includes stored, "<style"
    assert_not_includes stored, "<meta"
    assert_not_includes stored, "charset"
    assert_not_includes stored, "<script"
    assert_not_includes stored, "drop-this-script"
  end

  test "stores an unresolved cid image alt as text" do
    ticket = Support::Ticket.create!(
      priority: :normal, subject: "Help", content: "Opening", admin: admins(:external))

    ingest(
      "To" => ticket.inbound_email,
      "From" => admins(:external).email,
      "TextBody" => "See the photo",
      "HtmlBody" => %(<div>See <img src="cid:missing@mail" alt="image.png"></div>),
      "MessageID" => "inbound-cid-alt",
      "Headers" => [ { "Name" => "Message-ID", "Value" => "<inbound-cid-alt@mail>" } ])

    stored = stored_html(ticket.messages.order(:id).last)

    assert_includes stored, "[image.png]"
    assert_includes stored, "See"
    assert_not_includes stored, "cid:"
    assert_not_includes stored, "<img"
  end

  test "drops an unresolved cid image without alt" do
    ticket = Support::Ticket.create!(
      priority: :normal, subject: "Help", content: "Opening", admin: admins(:external))

    ingest(
      "To" => ticket.inbound_email,
      "From" => admins(:external).email,
      "TextBody" => "See this",
      "HtmlBody" => %(<div>See this<img src="cid:missing@mail"></div>),
      "MessageID" => "inbound-cid-blank",
      "Headers" => [ { "Name" => "Message-ID", "Value" => "<inbound-cid-blank@mail>" } ])

    stored = stored_html(ticket.messages.order(:id).last)

    assert_includes stored, "See this"
    assert_not_includes stored, "cid:"
    assert_not_includes stored, "<img"
  end

  test "keeps a resolved cid image and drops unresolved ones" do
    ticket = Support::Ticket.create!(
      priority: :normal, subject: "Help", content: "Opening", admin: admins(:external))
    png = Base64.strict_encode64("fake-png")
    html = [
      %(<div>See <img src="cid:shot@mail" alt="kept">),
      %(<img src="cid:missing@mail" alt="image.png">),
      %(<img src="cid:gone@mail"></div>)
    ].join(" ")

    ingest(
      "To" => ticket.inbound_email,
      "From" => admins(:external).email,
      "TextBody" => "See screenshot",
      "HtmlBody" => html,
      "MessageID" => "inbound-cid-mix",
      "Headers" => [ { "Name" => "Message-ID", "Value" => "<inbound-cid-mix@mail>" } ],
      "Attachments" => [ {
        "Name" => "shot.png",
        "ContentType" => "image/png",
        "ContentID" => "shot@mail",
        "ContentLength" => 8,
        "Content" => png
      } ])

    message = ticket.messages.order(:id).last
    stored = stored_html(message)

    assert_equal 0, message.attachments.count
    assert message.html.body.attachments.any?
    assert_includes stored, "action-text-attachment"
    assert_includes stored, "[image.png]"
    assert_not_includes stored, "cid:"
    assert_not_includes stored, "<img"
    assert_not_includes stored, "gone@mail"
  end

  test "drops an unresolved cid image from a converted quote" do
    html = <<~HTML
      <html><body>
        <div>Here is the answer</div>
        <blockquote type="cite">
          <div>On Monday, Jane Doe &lt;#{admins(:external).email}&gt; wrote:</div>
          <div>Hello from the member</div>
          <div><img alt="image.png" src="cid:shot@mail"></div>
        </blockquote>
      </body></html>
    HTML

    with_env(operator_env) do
      assert_difference "Support::Ticket.count" => 1, "Support::Message.count" => 2 do
        ingest(
          "To" => "ticket-#{Tenant.current}@#{Support::Ticket::INBOUND_DOMAIN}",
          "From" => "support+high@csa-admin.org",
          "Subject" => "Re: Informal help",
          "TextBody" => "",
          "HtmlBody" => html,
          "MessageID" => "convert-unresolved-cid",
          "Headers" => [ { "Name" => "Message-ID", "Value" => "<convert-unresolved-cid@mail>" } ])
      end
    end

    original = Support::Ticket.order(:id).last.messages.order(:id).first
    stored = stored_html(original)

    assert_includes stored, "Hello from the member"
    assert_includes stored, "[image.png]"
    assert_not_includes stored, "cid:"
    assert_not_includes stored, "<img"
  end

  test "puts convert file attachments on the opening admin message" do
    pdf = Base64.strict_encode64("fake-pdf")
    png = Base64.strict_encode64("fake-png")
    html = <<~HTML
      <html><body>
        <div>Here is the answer</div>
        <div><img src="cid:reply@mail" alt="shot"></div>
        <blockquote type="cite">
          <div>On Monday, Jane Doe &lt;#{admins(:external).email}&gt; wrote:</div>
          <div>Hello from the member</div>
        </blockquote>
      </body></html>
    HTML

    with_env(operator_env) do
      assert_difference "Support::Ticket.count" => 1, "Support::Message.count" => 2 do
        ingest(
          "To" => "ticket-acme@support.csa-admin.org",
          "From" => "support+high@csa-admin.org",
          "Subject" => "Re: Informal help",
          "TextBody" => "Here is the answer\n\nOn Monday, Jane Doe <#{admins(:external).email}> wrote:\nHello from the member",
          "HtmlBody" => html,
          "Headers" => [ { "Name" => "Message-ID", "Value" => "<convert-files@mail>" } ],
          "Attachments" => [
            {
              "Name" => "note.pdf",
              "ContentType" => "application/pdf",
              "ContentLength" => 8,
              "Content" => pdf
            },
            {
              "Name" => "shot.png",
              "ContentType" => "image/png",
              "ContentID" => "reply@mail",
              "ContentLength" => 8,
              "Content" => png
            }
          ])
      end
    end

    ticket = Support::Ticket.order(:id).last
    original, reply = ticket.messages.order(:id).to_a
    assert_equal "admin", original.author
    assert_equal [ "note.pdf" ], original.attachments.map { |file| file.file.filename.to_s }
    assert_equal 0, reply.attachments.count
    assert reply.html.body.attachments.any?
    assert_empty original.html.body.attachments
  end

  test "converts an apple mail html-only cite with a header blockquote and inline image" do
    png = Base64.strict_encode64("fake-png")
    html = <<~HTML
      <html><body>
        <div dir="ltr">
          <div>Here is the answer</div>
          <div>++</div>
          <div>Thibaud</div>
        </div>
        <div dir="ltr">
          <blockquote type="cite">On 13 Oct 2026, at 06:19, Jane Doe &lt;#{admins(:external).email}&gt; wrote:<br><br></blockquote>
        </div>
        <blockquote type="cite">
          <div dir="ltr">
            <div>Hello from the member</div>
            <div><img alt="image.png" src="cid:shot@mail"></div>
            <div>---</div>
            <div>Jane Doe</div>
            <div>Org desk</div>
          </div>
        </blockquote>
      </body></html>
    HTML

    with_env(operator_env) do
      assert_difference "Support::Ticket.count" => 1, "Support::Message.count" => 2 do
        ingest(
          "To" => "ticket-acme@support.csa-admin.org",
          "From" => "support+high@csa-admin.org",
          "Subject" => "Re: Informal help",
          "TextBody" => "",
          "StrippedTextReply" => "",
          "HtmlBody" => html,
          "MessageID" => "convert-html-only",
          "Headers" => [ { "Name" => "Message-ID", "Value" => "<convert-html-only@mail>" } ],
          "Attachments" => [ {
            "Name" => "image.png",
            "ContentType" => "image/png",
            "ContentID" => "shot@mail",
            "ContentLength" => 8,
            "Content" => png
          } ])
      end
    end

    ticket = Support::Ticket.order(:id).last
    original, reply = ticket.messages.order(:id).to_a
    assert original.body.present?
    assert reply.body.present?
    assert_includes original.body, "Hello from the member"
    assert_not_includes original.body, "Here is the answer"
    assert_not_includes original.body, "On 13 Oct"
    assert_includes original.html.to_s, "Hello from the member"
    assert_includes reply.body, "Here is the answer"
    assert_not_includes reply.body, "Hello from the member"
    assert_not_includes reply.html.to_s, "On 13 Oct"
    assert original.html.body.attachments.any?
    assert_equal 0, original.attachments.count
    assert_equal 0, reply.attachments.count
    assert_not_includes original.html.to_s, "cid:"
    assert_empty reply.html.body.attachments
  end

  test "converts an apple mail message whose inline image trails the closing quote" do
    png = Base64.strict_encode64("fake-png")
    html = <<~HTML
      <html><body>
        <div style="font-family:Helvetica;font-size:14px">
          <div>Hey Jane,</div>
          <div><br></div>
          <div>Thanks for the screenshot, I fixed it.</div>
          <div><br></div>
          <div>On 19 Dec 2026, at 19:10, #{admins(:external).email} wrote:</div>
          <blockquote type="cite"><p>Dear Support,<br><br>Do you see in the picture why it is not working?<br><br>Greetings<br>Jane</p></blockquote>
        </div>
        <img alt="screenshot.png" src="cid:trailing-shot@mail" width="640">
      </body></html>
    HTML
    text = [
      "Hey Jane,",
      "",
      "Thanks for the screenshot, I fixed it.",
      "",
      "On 19 Dec 2026, at 19:10, #{admins(:external).email} wrote:",
      "> Dear Support,",
      "> ",
      "> Do you see in the picture why it is not working?",
      "> ",
      "> Greetings",
      "> Jane",
      "> ",
      "\uFFFC"
    ].join("\n")

    with_env(operator_env) do
      assert_difference "Support::Ticket.count" => 1, "Support::Message.count" => 2 do
        ingest(
          "To" => "ticket-acme@support.csa-admin.org",
          "From" => "support+high@csa-admin.org",
          "Subject" => "Re: Informal help",
          "TextBody" => text,
          "HtmlBody" => html,
          "Headers" => [ { "Name" => "Message-ID", "Value" => "<convert-trailing-img@mail>" } ],
          "Attachments" => [ {
            "Name" => "screenshot.png",
            "ContentType" => "image/png",
            "ContentID" => "trailing-shot@mail",
            "ContentLength" => 8,
            "Content" => png
          } ])
      end
    end

    ticket = Support::Ticket.order(:id).last
    original, reply = ticket.messages.order(:id).to_a
    assert_equal "admin", original.author
    assert_equal admins(:external), original.admin
    assert_includes original.body, "Do you see in the picture why it is not working?"
    assert_not_includes original.body, "Thanks for the screenshot"
    assert_not_includes original.body, "\uFFFC"
    assert_not_includes original.html.to_s, "blockquote"
    assert_not_includes original.html.to_s, "wrote:"
    assert_not_includes original.html.to_s, "cid:"
    assert original.html.body.attachments.any?
    assert_equal 0, original.attachments.count

    assert_equal "support", reply.author
    assert_includes reply.body, "Thanks for the screenshot, I fixed it."
    assert_not_includes reply.body, "Do you see in the picture"
    assert_not_includes reply.html.to_s, "blockquote"
    assert_not_includes reply.html.to_s, "wrote:"
    assert_empty reply.html.body.attachments
    assert_equal 0, reply.attachments.count
  end

  test "converts a plain text apple mail message with quoted lines and trailing object replacement character" do
    text = [
      "Hey Jane,",
      "",
      "Thanks for the screenshot, I fixed it.",
      "",
      "On 19 Dec 2026, at 19:10, #{admins(:external).email} wrote:",
      "> Dear Support,",
      "> ",
      "> Do you see why this failed?",
      "> ",
      "> Greetings",
      "> ",
      "\uFFFC"
    ].join("\n")

    with_env(operator_env) do
      assert_difference "Support::Ticket.count" => 1, "Support::Message.count" => 2 do
        ingest(
          "To" => "ticket-acme@support.csa-admin.org",
          "From" => "support+high@csa-admin.org",
          "Subject" => "Re: Informal help",
          "TextBody" => text,
          "Headers" => [ { "Name" => "Message-ID", "Value" => "<convert-plain-fffc@mail>" } ])
      end
    end

    ticket = Support::Ticket.order(:id).last
    original, reply = ticket.messages.order(:id).to_a
    assert_equal "admin", original.author
    assert_equal "Dear Support,\n\nDo you see why this failed?\n\nGreetings", original.body
    assert_not_includes Support::MessageFormat.to_html(original.body), "<blockquote>"
    assert_equal "support", reply.author
    assert_includes reply.body, "Thanks for the screenshot, I fixed it."
    assert_not_includes reply.body, "Do you see why this failed?"
    assert_not_includes reply.body, "\uFFFC"
  end

  test "converts apple mail sibling cite paragraphs into the original" do
    html = <<~HTML
      <html><body>
        <div>Here is the answer</div>
        <blockquote type="cite"><div>Quoted question?</div></blockquote>
        <div>Yes, that works.</div>
        <div>On 13 Oct 2026, at 06:19, Jane Doe &lt;#{admins(:external).email}&gt; wrote:</div>
        <div>
          <blockquote type="cite">Coucou</blockquote>
          <blockquote type="cite"><br></blockquote>
          <blockquote type="cite">Avant tout merci pour le suivi.</blockquote>
          <blockquote type="cite"><br></blockquote>
          <blockquote type="cite">En gros le panier est bien arrivé.</blockquote>
        </div>
      </body></html>
    HTML

    with_env(operator_env) do
      assert_difference "Support::Ticket.count" => 1, "Support::Message.count" => 2 do
        ingest(
          "To" => "ticket-acme@support.csa-admin.org",
          "From" => "support+high@csa-admin.org",
          "Subject" => "Re: Informal help",
          "TextBody" => "",
          "StrippedTextReply" => "",
          "HtmlBody" => html,
          "MessageID" => "convert-sibling-cites",
          "Headers" => [ { "Name" => "Message-ID", "Value" => "<convert-sibling-cites@mail>" } ])
      end
    end

    ticket = Support::Ticket.order(:id).last
    original, reply = ticket.messages.order(:id).to_a
    assert_equal "admin", original.author
    assert_equal admins(:external), original.admin
    assert_includes original.body, "Coucou"
    assert_includes original.body, "Avant tout merci pour le suivi."
    assert_includes original.body, "bien arrivé"
    assert_match(/Coucou\n\nAvant tout merci pour le suivi\./, original.body)
    assert_not_includes original.body, "Here is the answer"
    assert_not_includes original.body, "Quoted question"
    assert_not_includes original.html.to_s, "blockquote"
    assert_includes original.html.to_s, "<p>Coucou</p>"
    assert_equal "support", reply.author
    assert_includes reply.body, "Here is the answer"
    assert_includes reply.html.to_s, "Quoted question?"
    assert_includes reply.html.to_s, "blockquote"
    assert_not_includes reply.body, "Coucou"
    assert_not_includes reply.html.to_s, "bien arrivé"
  end

  test "converts a plain text inline reply and drops the quoted signature" do
    payload = inline_payload(
      "To" => "ticket-acme@support.csa-admin.org",
      "From" => "support+high@csa-admin.org",
      "MessageID" => "convert-inline-quotes")

    with_env(operator_env) do
      assert_difference "Support::Ticket.count" => 1, "Support::Message.count" => 2 do
        ingest(payload)
      end
    end

    ticket = Support::Ticket.order(:id).last
    original, reply = ticket.messages.order(:id).to_a
    assert_equal "admin", original.author
    assert_equal "support", reply.author
    assert_includes original.body, "The basket did not arrive."
    assert_not_includes original.body, "Example Farm"
    assert_not_includes original.body, "www.example.org"
    assert_not_includes original.body, "+00 00 000 00 00"
    assert_includes reply.body, "> quote 1"
    assert_includes reply.body, "answer 1"
    assert_includes reply.body, "answer 2"
    assert_includes reply.body, "A paragraph."
    assert_not_includes reply.body, "did not arrive"
    assert_not_includes reply.body, "Example Farm"
  end

  test "appends a plain text inline reply without cutting at the first quote" do
    ticket = Support::Ticket.create!(
      priority: :normal,
      subject: "Help",
      content: "Opening",
      admin: admins(:external))
    payload = inline_payload(
      "To" => ticket.inbound_email,
      "From" => admins(:external).email,
      "MessageID" => "append-inline-quotes")

    with_env(operator_env) do
      ingest(payload)
    end

    message = ticket.messages.order(:id).last
    assert_equal "admin", message.author
    assert_includes message.body, "> quote 1"
    assert_includes message.body, "answer 1"
    assert_includes message.body, "closing"
    assert_not_includes message.body, "did not arrive"
    assert_not_includes message.body, "Example Farm"
  end

  test "parses html inline quotes instead of the stripped text" do
    html = <<~HTML
      <html><body>
        <div>Salut Jane,</div>
        <blockquote type="cite"><div>quote 1</div></blockquote>
        <div>answer 1</div>
        <blockquote type="cite">
          <div>On Monday, Jane Doe &lt;#{admins(:external).email}&gt; wrote:</div>
          <div>The basket did not arrive.</div>
        </blockquote>
      </body></html>
    HTML
    inbound = Support::Inbound.parse(inline_payload(
      "HtmlBody" => html,
      "From" => "support+high@csa-admin.org"))

    assert_includes inbound.reply.body, "answer 1"
    assert_includes inbound.reply.html, "quote 1"
    assert_not_includes inbound.reply.body, "did not arrive"
    assert_includes inbound.original.body, "did not arrive"
  end

  def stored_html(message)
    message.reload
    message.rich_text_html.body_before_type_cast.to_s
  end

  def inline_payload(extras)
    text = <<~TEXT.sub("DELIMITER", "> -- ")
      Salut Jane,

      Merci pour ton retour !

      > quote 1
      answer 1

      > quote 2
      answer 2

      A paragraph.

      closing

      On Monday, Jane Doe <#{admins(:external).email}> wrote:
      > The basket did not arrive.
      >
      DELIMITER
      > Jane Doe
      > Example Farm
      > +00 00 000 00 00
      > www.example.org
    TEXT
    {
      "Subject" => "Re: Help",
      "TextBody" => text,
      "HtmlBody" => "",
      "StrippedTextReply" => "Salut Jane,\n\nMerci pour ton retour !",
      "Headers" => [ {
        "Name" => "Message-ID",
        "Value" => "<#{extras["MessageID"]}@mail>"
      } ]
    }.merge(extras)
  end
end
