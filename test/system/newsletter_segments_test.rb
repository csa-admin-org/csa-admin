# frozen_string_literal: true

require "application_system_test_case"

class NewsletterSegmentsTest < ApplicationSystemTestCase
  test "SEPA mandate field is hidden when SEPA is not configured" do
    sign_in admins(:super)
    visit new_newsletter_segment_path

    assert_no_selector "select#newsletter_segment_sepa"
  end

  test "SEPA mandate field is shown and persisted when SEPA is configured" do
    german_org(languages: %w[en], sepa_creditor_identifier: "DE98ZZZ09999999999")

    sign_in admins(:super)
    visit new_newsletter_segment_path

    assert_selector "select#newsletter_segment_sepa"

    fill_in "Title", with: "Active members without SEPA"
    select "active", from: "State"
    select "No", from: "SEPA mandate"
    click_button "Create Audience segment"

    segment = Newsletter::Segment.last
    assert_equal "Active members without SEPA", segment.title
    assert_equal "active", segment.member_state
    assert_same false, segment.sepa

    visit edit_newsletter_segment_path(segment)
    assert_equal "false", find("select#newsletter_segment_sepa").value
    select "Yes", from: "SEPA mandate"
    click_button "Update Audience segment"

    assert_same true, segment.reload.sepa

    visit edit_newsletter_segment_path(segment)
    select "", from: "SEPA mandate"
    click_button "Update Audience segment"

    assert_nil segment.reload.sepa
  end
end
