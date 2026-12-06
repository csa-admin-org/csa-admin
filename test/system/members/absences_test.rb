# frozen_string_literal: true

require "application_system_test_case"

class Members::AbsencesTest < ApplicationSystemTestCase
  setup { travel_to "2024-01-01" }

  test "adds new absence" do
    member = members(:john)
    login(member)

    click_on "Absences"

    fill_in "Start", with: 2.weeks.from_now
    fill_in "End", with: 3.weeks.from_now
    fill_in "Note", with: "I will be absent, but I will still pay!"

    click_button "Submit"

    assert_text "Thank you for informing us!"
    assert_text "These baskets are not refunded"
    assert_text "#{I18n.l(2.weeks.from_now.to_date)} – #{I18n.l(3.weeks.from_now.to_date)}"

    absence = member.absences.last
    note_tooltip = find("#tooltip-absence-#{absence.id}")
    assert_equal "I will be absent, but I will still pay!", note_tooltip.text

    assert_equal 2.weeks.from_now.to_date, absence.started_on
    assert_equal 3.weeks.from_now.to_date, absence.ended_on
    assert_equal "I will be absent, but I will still pay!", absence.note
    assert_equal member.sessions.last.id, absence.session_id
  end
end
