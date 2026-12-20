# frozen_string_literal: true

require "application_system_test_case"

class NewsletterTemplatesTest < ApplicationSystemTestCase
  test "edit newsletter template with header, content/freeform blocks, and footer" do
    travel_to "2024-01-01"
    Newsletter::Template.create_defaults!
    template = Newsletter::Template.title_eq("Next delivery").first!

    sign_in admins(:super)
    visit edit_newsletter_template_path(template)

    assert_selector '.template-sections-list fieldset.template-section[data-template-sections-target="row"]', count: 4
    assert_selector ".template-sections-list fieldset.template-section--content", count: 3
    assert_selector ".template-sections-list fieldset.template-section--freeform", count: 1
    assert_selector "button.template-sections-add", count: 2

    header_editor = find('lexxy-editor[name="newsletter_template[header_block_attributes][content_en]"]')
    assert_includes header_editor[:value], "basket.shifted"

    mid_editor = find('lexxy-editor[name="newsletter_template[body_blocks_attributes][1][content_en]"]')
    assert_includes mid_editor[:value], "basket.contents.size"

    footer_editor = find('lexxy-editor[name="newsletter_template[footer_block_attributes][content_en]"]')
    assert_includes footer_editor[:value], "member.activities_url"
  end

  test "new newsletter template renders default editable content block" do
    sign_in admins(:super)
    visit new_newsletter_template_path

    assert_selector '.template-sections-list fieldset.template-section[data-template-sections-target="row"]', count: 1
    assert_selector ".template-sections-list fieldset.template-section--content", count: 1
    assert_selector 'input[name="newsletter_template[body_blocks_attributes][0][block_id]"][value="text"]'
  end

  test "duplicating a newsletter template copies header, body, and footer blocks" do
    Newsletter::Template.create_defaults!
    template = Newsletter::Template.title_eq("Next delivery").first!

    sign_in admins(:super)
    visit new_newsletter_template_path(template_id: template.id)

    assert_selector '.template-sections-list fieldset.template-section[data-template-sections-target="row"]', count: 4
    header_editor = find('lexxy-editor[name="newsletter_template[header_block_attributes][content_en]"]')
    assert_includes header_editor[:value], "basket.shifted"
  end
end
