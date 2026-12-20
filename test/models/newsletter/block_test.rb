# frozen_string_literal: true

require "test_helper"

class Newsletter::BlockTest < ActiveSupport::TestCase
  test "validates escaped comparison operators and standalone control tags" do
    newsletter = newsletters(:simple)
    block = Newsletter::Block.new(
      newsletter: newsletter,
      block_id: "text",
      content_en: '<p>{% if basket.quantity &gt; 0 %}</p><p><a href="{{%20member.page_url%20}}">Account</a></p><p>{% endif %}</p>'
    )

    assert_predicate block, :valid?
  end

  test "renders normalized comparison operators, unwrapped control tags, and decoded liquid hrefs in newsletter email" do
    travel_to "2024-04-01"
    newsletter = newsletters(:simple)
    block = Newsletter::Block.find_or_initialize_by(newsletter: newsletter, block_id: "main")
    block.update!(
      content_en: '<p>{% if basket.quantity &gt; 0 %}</p><p>Visit <a href="{{%20member.page_url%20}}">your page</a></p><p>{% endif %}</p>'
    )

    mail = NewsletterMailer.with(
      template: newsletter.template,
      template_contents: newsletter.template.snapshot_contents,
      blocks: [ block ],
      member: members(:john),
      to: "john@doe.com",
      subject: "News"
    ).newsletter_email

    html = mail.body.to_s
    assert_includes html, 'href="https://members.acme.test"'
    assert_includes html, "your page"
    assert_not_includes html, "<p></p>"
  end

  test "public projection normalizes escaped operators and percent-encoded liquid hrefs" do
    template = newsletter_templates(:simple)
    template.editable_blocks.first.update!(block_id: "text", public_content: true)
    template.update!(feed_enabled: true)
    newsletter = Newsletter.create!(
      template: template,
      audience: "member_state::active",
      subject_en: "Public update",
      blocks_attributes: [
        {
          block_id: "text",
          content_en: '<p>{% if organization.name != "" %}</p><p><a href="{{%20organization.url%20}}">{{ organization.name }}</a></p><p>{% endif %}</p>'
        }
      ]
    )

    projection = Newsletter::PublicProjection.new(newsletter, locale: "en")
    section_html = projection.sections.first["html"]

    assert_includes section_html, 'href="https://www.acme.test"'
    assert_includes section_html, "Acme"
    assert_not_includes section_html, "<p></p>"
  end

  test "decodes and renders lexxy liquid blocks in newsletter block" do
    newsletter = newsletters(:simple)
    block = Newsletter::Block.new(
      newsletter: newsletter,
      block_id: "text",
      content_en: '<p>News</p><liquid-button data-url="organization.url">Website</liquid-button><liquid-highlight><p>Note</p></liquid-highlight>'
    )

    assert_predicate block, :valid?
    stored = block.content_en.to_s
    assert_includes stored, "{% button organization.url %}"
    assert_includes stored, "{% highlight %}"
    assert_not_includes stored, "<liquid-button"

    editor_html = Liquid::LexxyCodec.to_editor_html(block.content_en.to_editor_html)
    assert_includes editor_html, '<liquid-button data-url="organization.url">Website</liquid-button>'
    assert_includes editor_html, "<liquid-highlight><p>Note</p></liquid-highlight>"
  end

  test "rejects malformed raw html before action text auto-repair" do
    newsletter = newsletters(:simple)
    block = Newsletter::Block.new(
      newsletter: newsletter,
      block_id: "text",
      content_en: "<p>Unclosed <strong>tag</p>"
    )

    assert_not block.valid?
    assert_predicate block.errors[:content_en], :any?
  end
end
