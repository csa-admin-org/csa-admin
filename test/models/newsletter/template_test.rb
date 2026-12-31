# frozen_string_literal: true

require "test_helper"

class Newsletter::TemplateTest < ActiveSupport::TestCase
  test "audit title and feed_enabled changes" do
    session = sessions(:ultra)
    Current.session = session
    template = newsletter_templates(:simple)

    assert_difference -> { Audit.count }, 1 do
      template.update!(title_en: "Updated Simple")
    end

    audit = template.audits.last
    assert_equal session, audit.session
    assert_equal "Updated Simple", audit.audited_changes["titles"].last["en"]
  end

  test "validate unique block_ids across body_blocks" do
    template = Newsletter::Template.new(
      title_en: "Dup Test",
      body_blocks_attributes: [
        { role: "body", position: 0, block_id: "main" },
        { role: "body", position: 1, block_id: "main" }
      ]
    )

    assert_not template.valid?
    assert_includes template.errors[:base],
      "The identifiers of the content blocks must be unique"
    assert template.body_blocks[1].errors[:block_id].any?
  end

  test "validate block_id format and presence for editable content blocks" do
    template = Newsletter::Template.new(
      title_en: "Bad ID",
      body_blocks_attributes: [
        { role: "body", kind: "content", position: 0, block_id: "bad id!" },
        { role: "body", kind: "content", position: 1, block_id: "" }
      ]
    )

    assert_not template.valid?
    assert template.body_blocks[0].errors[:block_id].any?
    assert template.body_blocks[1].errors[:block_id].any?
  end

  test "validate block liquid syntax and HTML syntax" do
    template = Newsletter::Template.new(
      title_en: "Broken Liquid",
      header_block_attributes: { role: "header", content_en: "Hello {% foo %}" }
    )
    assert_not template.valid?
    assert_includes template.header_block.errors[:content_en], "Liquid syntax error: Unknown tag 'foo'"

    bad_html = Newsletter::Template.new(
      title_en: "Broken HTML",
      header_block_attributes: { role: "header", content_en: "<p>Hello<//p>" }
    )
    assert_not bad_html.valid?
    assert_includes bad_html.header_block.errors[:content_en],
      "HTML error at line 1: Invalid first character of tag name"
  end

  test "validate at least one block must be present" do
    template = Newsletter::Template.new(title_en: "Empty")
    assert_not template.valid?
    assert template.errors[:base].any?
  end

  test "ordered_blocks orders header, body by position, then footer" do
    template = Newsletter::Template.create!(
      title_en: "Ordered",
      header_block_attributes: { role: "header", content_en: "<p>Top</p>" },
      body_blocks_attributes: [
        { role: "body", position: 1, block_id: "second", title_en: "Second" },
        { role: "body", position: 0, block_id: "first", title_en: 'L\'été "2026"', public_content: true },
        { role: "body", position: 2, content_en: "<p>Middle note</p>" }
      ],
      footer_block_attributes: { role: "footer", content_en: "<p>Bottom</p>" }
    )

    template.reload
    assert_equal %w[header body body body footer], template.ordered_blocks.map(&:role)
    assert_equal %w[first second], template.content_block_ids
    assert_equal %w[first], template.public_content_block_ids
    assert_equal 'L\'été "2026"', template.editable_blocks.first.title_en
  end

  test "mail_preview renders ordered blocks, titles, default content, and Active Storage images" do
    blob = ActiveStorage::Blob.create_and_upload!(
      io: file_fixture("logo.png").open,
      filename: "banner.png",
      content_type: "image/png"
    )
    template = Newsletter::Template.create!(
      title_en: "Preview Test",
      header_block_attributes: {
        role: "header",
        content_en: %(<p>Hello {{ member.name }},</p><action-text-attachment sgid="#{blob.attachable_sgid}" content-type="image/png" alt="Farm banner" width="400"></action-text-attachment>)
      },
      body_blocks_attributes: [
        { role: "body", position: 0, block_id: "main", title_en: "Content Title", content_en: "<p>Example Text {{ member.name }}</p>" },
        { role: "body", position: 1, block_id: "second", title_en: "Second Title" },
        { role: "body", position: 2, block_id: "third", content_en: "<p>Third Content</p>" }
      ],
      footer_block_attributes: {
        role: "footer",
        content_en: "<p>bla bla</p>"
      }
    )

    template.liquid_data_preview_yamls = {
      "en" => <<~YAML
        member:
          name: Bob Dae
        subject: Newsletter
      YAML
    }

    mail = template.mail_preview("en")
    doc = Nokogiri::HTML5.parse(mail)

    assert_includes mail, "Hello Bob Dae,"
    assert_includes mail, "bla bla</p>"
    assert_includes mail, 'alt="Farm banner"'
    assert_match %r{https://members\.acme\.test/rails/active_storage/representations/redirect/[^"]+/banner\.png}, mail
    assert_no_match(/<action-text-attachment/i, mail)

    main_box = doc.at_css(".content-block--preview#main")
    assert_not_nil main_box
    assert_equal "#main", main_box.at_css(".content-block__badge")&.text
    assert_equal "Content Title", main_box.at_css("h2.content_title")&.text
    assert_includes main_box.text, "Example Text Bob Dae"
    assert_nil main_box.at_css(".content-block__placeholder")

    second_box = doc.at_css(".content-block--preview#second")
    assert_not_nil second_box
    assert_equal "#second", second_box.at_css(".content-block__badge")&.text
    assert_equal "Second Title", second_box.at_css("h2.content_title")&.text
    assert_equal I18n.t("newsletters.template.editable_block_placeholder", locale: :en),
      second_box.at_css(".content-block__placeholder")&.text

    third_box = doc.at_css(".content-block--preview#third")
    assert_not_nil third_box
    assert_equal "#third", third_box.at_css(".content-block__badge")&.text
    assert_nil third_box.at_css("h2.content_title")
    assert_includes third_box.text, "Third Content"
    assert_nil third_box.at_css(".content-block__placeholder")
  end

  test "editable block preview boxes appear only in template preview, never in newsletter preview, sent emails, or public feed" do
    travel_to "2024-01-01"
    Newsletter::Template.create_defaults!
    template = Newsletter::Template.title_eq("Next delivery").first!
    template.update!(feed_enabled: true)

    template_preview = template.mail_preview("en")
    template_doc = Nokogiri::HTML5.parse(template_preview)
    %w[intro events recipe].each do |block_id|
      box = template_doc.at_css(".content-block--preview##{block_id}")
      assert_not_nil box, "Expected preview box for ##{block_id}"
      assert_equal "##{block_id}", box.at_css(".content-block__badge")&.text
      assert_not_nil box.at_css(".content-block__placeholder")
    end
    assert_equal "Upcoming Events", template_doc.at_css(".content-block--preview#events h2.content_title")&.text
    assert_nil template_doc.at_css(".content-block--preview#intro h2.content_title")

    newsletter = Newsletter.create!(
      template: template,
      audience: "member_state::active",
      subject_en: "Weekly Delivery",
      blocks_attributes: {
        "0" => { block_id: "intro", content_en: "<p>Hello everyone</p>" },
        "1" => { block_id: "events", content_en: "" },
        "2" => { block_id: "recipe", content_en: "" }
      }
    )

    newsletter_preview = newsletter.mail_preview("en")
    assert_includes newsletter_preview, "Hello everyone"
    assert_not_includes newsletter_preview, "content-block--preview"
    assert_not_includes newsletter_preview, "content-block__badge"
    assert_not_includes newsletter_preview, "content-block__placeholder"
    assert_not_includes newsletter_preview, "Upcoming Events"

    projection_html = newsletter.public_projection(locale: "en").payload["sections"].map { |s| s["html"] }.join
    assert_includes projection_html, "Hello everyone"
    assert_not_includes projection_html, "content-block--preview"
    assert_not_includes projection_html, "content-block__badge"
    assert_not_includes projection_html, "content-block__placeholder"

    perform_enqueued_jobs { newsletter.send! }
    sent_body = ActionMailer::Base.deliveries.last.html_part.body.decoded
    assert_includes sent_body, "Hello everyone"
    assert_not_includes sent_body, "content-block--preview"
    assert_not_includes sent_body, "content-block__badge"
    assert_not_includes sent_body, "content-block__placeholder"
    assert_not_includes sent_body, "Upcoming Events"
  end

  test "duplicate_blocks_from copies header, body, footer, and image attachments" do
    blob = ActiveStorage::Blob.create_and_upload!(
      io: file_fixture("logo.png").open,
      filename: "header.png",
      content_type: "image/png"
    )
    source = Newsletter::Template.create!(
      title_en: "Original",
      header_block_attributes: {
        role: "header",
        content_en: %(<action-text-attachment sgid="#{blob.attachable_sgid}" content-type="image/png" alt="Header"></action-text-attachment>)
      },
      body_blocks_attributes: [
        { role: "body", position: 0, block_id: "intro", title_en: "Intro", public_content: true, content_en: "<p>Default</p>" }
      ],
      footer_block_attributes: { role: "footer", content_en: "<p>Bye</p>" }
    )

    copy = Newsletter::Template.new(title_en: "Original (Copy)")
    copy.duplicate_blocks_from(source)
    copy.save!
    copy.reload

    assert_includes copy.header_block.content_en.to_editor_html, blob.attachable_sgid
    assert_equal %w[intro], copy.content_block_ids
    assert_equal "Intro", copy.editable_blocks.first.title_en
    assert copy.editable_blocks.first.public_content?
    assert_includes copy.footer_block.content_en.to_editor_html, "<p>Bye</p>"
  end

  test "send newsletter with Active Storage image in template header renders public URL" do
    travel_to "2024-01-01"
    blob = ActiveStorage::Blob.create_and_upload!(
      io: file_fixture("logo.png").open,
      filename: "header-img.png",
      content_type: "image/png"
    )
    template = newsletter_templates(:simple)
    template.header_block.update!(
      content_en: %(<p>Hello {{ member.name }},</p><action-text-attachment sgid="#{blob.attachable_sgid}" content-type="image/png" alt="Header"></action-text-attachment>)
    )
    newsletter = Newsletter.create!(
      template: template,
      audience: "member_state::active",
      subject: "With Header Image",
      blocks_attributes: {
        "0" => { block_id: "main", content_en: "<p>Body</p>" }
      }
    )

    perform_enqueued_jobs { newsletter.send! }

    mail_body = ActionMailer::Base.deliveries.first.parts.map(&:body).join
    assert_match %r{https://members\.acme\.test/rails/active_storage/representations/redirect/[^"]+/header-img\.png}, mail_body
    assert_no_match(/<action-text-attachment/i, mail_body)
  end

  test "send default simple template" do
    Newsletter::Template.create_defaults!
    template = Newsletter::Template.title_eq("Simple text").first!
    newsletter = Newsletter.create!(
      template: template,
      audience: "member_state::active",
      subject: "Texte simple test",
      blocks_attributes: {
        "0" => { block_id: "text", content_en: "Hello {{ member.name }}" }
      })

    assert_difference -> { newsletter.mail_delivery_emails.processing.count }, 2 do
      perform_enqueued_jobs { newsletter.send! }
    end

    email = ActionMailer::Base.deliveries.find { |mail| mail.to == %w[john@doe.com] }
    assert_equal "Texte simple test", email.subject
    mail_body = email.parts.map(&:body).join
    assert_includes mail_body, "Hello John Doe"
  end

  test "send default next delivery template" do
    travel_to "2024-01-01"
    Newsletter::Template.create_defaults!
    template = Newsletter::Template.title_eq("Next delivery").first!
    newsletter = Newsletter.create!(
      template: template,
      audience: "member_state::active",
      subject: "Next delivery test",
      blocks_attributes: {
        "0" => { block_id: "intro", content_en: "Intro {{ member.name }}!" },
        "2" => { block_id: "events", content_en: "Fun marker" },
        "3" => { block_id: "recipe", content_en: "" }
      })

    assert_difference -> { newsletter.mail_delivery_emails.processing.count }, 2 do
      perform_enqueued_jobs { newsletter.send! }
    end

    email = ActionMailer::Base.deliveries.find { |mail| mail.to == %w[jane@doe.com] }
    assert_equal "Next delivery test", email.subject
    mail_body = email.parts.map(&:body).join
    assert_includes mail_body, "Intro Jane Doe!"
    assert_not_includes mail_body, "Basket Contents"
    assert_includes mail_body, "Upcoming Events"
    assert_includes mail_body, "Fun marker"
    assert_not_includes mail_body, "Recipe"

    assert_includes mail_body, "Here are the upcoming activities where we still need people:"
    assert_includes mail_body, "Help with the harvest, Farm</li>"
    assert_includes mail_body, "Considering your current registrations, you still have"
    assert_includes mail_body, "2 activity(s)"
  end

  test "send default next delivery template (without activities)" do
    org(features: [])
    Newsletter::Template.create_defaults!
    template = Newsletter::Template.title_eq("Next delivery").first!
    newsletter = Newsletter.create!(
      template: template,
      audience: "member_state::active",
      subject: "Next delivery test",
      blocks_attributes: {
        "0" => { block_id: "intro", content_en: "Hello" },
        "2" => { block_id: "events", content_en: "" },
        "3" => { block_id: "recipe", content_en: "" }
      })

    assert_difference -> { newsletter.mail_delivery_emails.processing.count }, 2 do
      perform_enqueued_jobs { newsletter.send! }
    end

    email = ActionMailer::Base.deliveries.first
    mail_body = email.parts.map(&:body).join
    assert_not_includes mail_body, "Here are the upcoming activities where we still need people:"
  end

  test "send default next delivery template (with basket content)" do
    travel_to "2024-04-04"
    org(features: [])
    Newsletter::Template.create_defaults!
    template = Newsletter::Template.title_eq("Next delivery").first!
    newsletter = Newsletter.create!(
      template: template,
      audience: "delivery_id::#{deliveries(:thursday_1).gid}",
      subject: "Next delivery test",
      blocks_attributes: {
        "0" => { block_id: "intro", content_en: "Hello" },
        "2" => { block_id: "events", content_en: "" },
        "3" => { block_id: "recipe", content_en: "" }
      })

    create_basket_content(
      delivery: deliveries(:thursday_1),
      product: basket_content_products(:carrots),
      basket_size_ids_quantities: { large_id => 2000 },
      unit: "kg")
    create_basket_content(
      delivery: deliveries(:thursday_1),
      product: basket_content_products(:cucumbers),
      basket_size_ids_quantities: { large_id => 3 },
      unit: "pc")
    create_basket_content(
      delivery: deliveries(:thursday_1),
      depots: [ depots(:farm) ],
      product: basket_content_products(:cucumbers),
      basket_size_ids_quantities: { large_id => 3000 },
      unit: "kg")

    assert_difference -> { newsletter.mail_delivery_emails.processing.count } do
      perform_enqueued_jobs { newsletter.send! }
    end

    mail = ActionMailer::Base.deliveries.last
    assert_equal [ "jane@doe.com" ], mail.to
    mail_body = mail.parts.map(&:body).join
    assert_includes mail_body, "Large basket:</p>"
    assert_includes mail_body, ">Carrots (2.0\u202Fkg)</li>"
    assert_includes mail_body, ">Cucumbers (3\u202Fpc)</li>"
    assert_not_includes mail_body, ">Cucumbers (3.0\u202Fkg)</li>"

    assert_includes mail_body, "Complement(s): Bread"
  end

  test "escapes block titles in frozen snapshot rendering and rejects liquid delimiters in block titles" do
    template = newsletter_templates(:simple)
    block = template.editable_blocks.first

    block.title_en = "News {% evil %}"
    assert_not block.valid?
    assert_predicate block.errors[:title_en], :any?

    block.title_en = 'News & <Tips> "2026"'
    assert_predicate block, :valid?
    block.save!

    snapshot = template.snapshot_contents["en"]
    rendered = Liquid::Template.parse(snapshot).render("main_content" => "<p>Hello</p>")
    assert_includes rendered, '<h2 class="content_title">News &amp; &lt;Tips&gt; &quot;2026&quot;</h2>'
  end

  test "renaming a content block_id migrates draft newsletter blocks and leaves sent newsletters untouched" do
    template = newsletter_templates(:simple)
    template_block = template.editable_blocks.first
    old_id = template_block.block_id

    draft = Newsletter.create!(
      template: template,
      audience: "member_state::active",
      subject_en: "Draft",
      blocks_attributes: [ { block_id: old_id, content_en: "<p>Draft copy</p>" } ]
    )
    sent = newsletters(:simple)
    sent.update_columns(sent_at: 1.day.ago)
    sent_block = sent.association(:blocks).load_target.find { |b| b.block_id == old_id } ||
      Newsletter::Block.create!(newsletter: sent, block_id: old_id, content_en: "<p>Sent copy</p>")

    template_block.update!(block_id: "welcome")

    assert_equal "welcome", draft.reload.association(:blocks).load_target.first.block_id
    assert_equal old_id, sent_block.reload.block_id
  end

  test "destroying a persisted block and adding a new block with the same block_id succeeds in one save" do
    template = newsletter_templates(:simple)
    existing = template.editable_blocks.first
    old_id = existing.block_id

    template.update!(
      body_blocks_attributes: {
        "0" => { id: existing.id, _destroy: "1" },
        "1" => { kind: "content", position: 0, block_id: old_id, title_en: "Recreated", content_en: "<p>Fresh</p>" }
      }
    )

    template.reload
    assert_equal [ old_id ], template.content_block_ids
    assert_equal "Recreated", template.editable_blocks.first.title_en
    assert_not_equal existing.id, template.editable_blocks.first.id
  end
end
