# frozen_string_literal: true

require "test_helper"

class Newsletter::TemplateFeedTest < ActiveSupport::TestCase
  test "tracks public_content flag on editable body blocks" do
    template = Newsletter::Template.new(
      title_en: "Feed",
      body_blocks_attributes: [
        { role: "body", position: 0, block_id: "main", title_en: "Title", public_content: true },
        { role: "body", position: 1, block_id: "side", public_content: false },
        { role: "body", position: 2, block_id: "other" }
      ]
    )

    assert_equal [ true, false, false ], template.editable_blocks.map(&:public_content?)
    assert_equal %w[main], template.public_content_block_ids

    form_blocks = template.blocks.index_by(&:block_id)
    assert form_blocks["main"].public_content?
    assert_not form_blocks["main"].public_feed?
    assert_not form_blocks["side"].public_content?
    assert_not form_blocks["other"].public_content?

    template.feed_enabled = true
    feed_blocks = template.blocks.index_by(&:block_id)
    assert feed_blocks["main"].public_content?
    assert feed_blocks["main"].public_feed?
    assert_not feed_blocks["side"].public_content?
    assert feed_blocks["side"].public_feed?
  end

  test "static blocks cannot enable public_content" do
    block = Newsletter::Template::Block.new(
      template: newsletter_templates(:simple),
      role: "body",
      position: 5,
      block_id: nil,
      public_content: true,
      content_en: "<p>Static</p>"
    )
    block.validate
    assert_not block.public_content?
  end

  test "feed_enabled requires at least one public content block" do
    template = newsletter_templates(:simple)
    template.feed_enabled = true

    assert_not template.valid?
    assert_includes template.errors[:feed_enabled],
      'requires at least one editable content block with "Include in public feed" enabled'
  end

  test "feed_enabled is valid with a public content block" do
    template = newsletter_templates(:simple)
    template.editable_blocks.first.public_content = true
    template.feed_enabled = true

    assert template.valid?
  end

  test "email rendering ignores public_content flag" do
    template = Newsletter::Template.new(
      title_en: "Public preview",
      body_blocks_attributes: [
        {
          role: "body",
          position: 0,
          block_id: "main",
          title_en: "Content Title",
          public_content: true,
          content_en: "<p>Example Text {{ member.name }}</p>"
        }
      ]
    )
    template.liquid_data_preview_yamls = {
      "en" => <<~YAML
        member:
          name: Bob Dae
        subject: Newsletter
      YAML
    }

    mail = template.mail_preview("en")
    assert_includes mail, "Content Title</h2>"
    assert_includes mail, "Example Text Bob Dae"
  end

  test "feed_url present only when enabled" do
    template = newsletter_templates(:simple)
    assert_nil template.feed_url

    template.editable_blocks.first.update!(public_content: true)
    template.update!(feed_enabled: true)

    assert_match %r{\Ahttps://members\.acme\.test/newsletters\.atom\?template_id=#{template.id}\z}, template.feed_url
  end

  test "next_delivery default marks editorial blocks public but keeps feed disabled" do
    Newsletter::Template.create_defaults!

    next_delivery = Newsletter::Template.title_eq("Next delivery").first!
    assert_not next_delivery.feed_enabled?
    assert_equal %w[intro events recipe], next_delivery.public_content_block_ids

    simple = Newsletter::Template.title_eq("Simple text").first!
    assert_not simple.feed_enabled?
    assert_empty simple.public_content_block_ids
  end
end
