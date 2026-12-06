# frozen_string_literal: true

require "test_helper"

class Members::AbsencesControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "members.acme.test"
    org(features: [ :absence ])
  end

  test "does not offer to cancel an absence that started last fiscal year" do
    absence = travel_to("2023-12-01") {
      create_absence(
        member: members(:john),
        started_on: "2023-12-15",
        ended_on: "2024-06-15")
    }
    travel_to "2024-06-01"
    Current.reset
    login members(:john)

    get members_absences_path

    assert_response :success
    assert_select "form[action='#{members_absence_path(absence)}']", count: 0
  end

  test "cannot cancel an absence that started last fiscal year" do
    absence = travel_to("2023-12-01") {
      create_absence(
        member: members(:john),
        started_on: "2023-12-15",
        ended_on: "2024-06-15")
    }
    travel_to "2024-06-01"
    Current.reset
    login members(:john)

    assert_no_difference "Absence.count" do
      delete members_absence_path(absence)
    end
    assert_response :not_found
  end

  test "can still cancel a current fiscal year absence" do
    travel_to "2024-06-01"
    absence = create_absence(
      member: members(:john),
      started_on: "2024-06-10",
      ended_on: "2024-06-20")
    login members(:john)

    assert_difference "Absence.count", -1 do
      delete members_absence_path(absence)
    end
    assert_redirected_to members_absences_path
  end

  test "redirects to member page when absence is not a feature" do
    org(features: [])
    login(members(:john))

    get members_absences_path

    assert_redirected_to members_member_path
  end

  test "index respects absences_billed and absence_extra_text settings" do
    travel_to "2024-01-01"
    login(members(:john))

    org(absences_billed: false)
    get members_absences_path
    assert_response :success
    assert_select "p.form-copy-gap", count: 0

    org(absences_billed: true, absence_extra_text_only: false)
    Current.org.update!(absence_extra_text: "Special rules")
    get members_absences_path
    assert_response :success
    assert_select "p.form-copy-gap", text: /These baskets are not refunded/
    assert_select ".rich-text.form-copy-gap", text: /Special rules/

    org(absence_extra_text_only: true)
    get members_absences_path
    assert_response :success
    assert_select "p.form-copy-gap", count: 0
    assert_select ".rich-text.form-copy-gap", text: /Special rules/
  end

  test "index lists absences with delivery count" do
    travel_to "2024-01-01"
    login(members(:john))
    create_absence(started_on: "2024-04-01", ended_on: "2024-04-07")

    get members_absences_path

    assert_response :success
    assert_select ".absence-dates", text: /1 April 2024 – 7 April 2024 \(1 delivery\)/
  end

  test "index shows basket shift allowance notice when shifts are available" do
    travel_to "2024-01-01"
    org(basket_shifts_annually: 3)
    login(members(:john))

    get members_absences_path

    assert_response :success
    assert_select ".pane--notice", text: /You have 3 basket shifts remaining/
    assert_select ".pane--notice", text: /Once an absence is created, you can shift the delivery to another date\./
  end

  test "index shows basket shift notice with absences_included footnote" do
    travel_to "2024-01-01"
    org(basket_shifts_annually: 3)
    member = members(:john)
    member.current_membership.update!(absences_included_annually: 2)
    login(member)

    get members_absences_path

    assert_response :success
    assert_select ".pane--notice", text: /You have 3 basket shifts remaining/
    assert_select ".pane--notice .notice-note",
      text: /Included absences can also be shifted\. The shifted delivery will be billed, and your included absence remains available\./
  end

  test "index shows basket shift unlimited notice when no annual limit" do
    travel_to "2024-01-01"
    org(basket_shifts_annually: nil)
    login(members(:john))

    get members_absences_path

    assert_response :success
    assert_select ".pane--notice", text: /Once an absence is created, you can shift the delivery to another date\./
    assert_select ".pane--notice", text: /basket shifts remaining/, count: 0
  end

  test "index hides basket shift notice when feature is disabled" do
    travel_to "2024-01-01"
    org(basket_shifts_annually: 0)
    login(members(:john))

    get members_absences_path

    assert_response :success
    assert_select ".pane--notice", count: 0
  end

  test "index hides basket shift notice when no shifts remaining" do
    travel_to "2024-01-01"
    org(basket_shifts_annually: 1)
    login(members(:jane))

    source = baskets(:jane_5)
    target = baskets(:jane_6)
    BasketShift.create!(
      absence: absences(:jane_thursday_5),
      membership: source.membership,
      source_delivery: source.delivery,
      target_delivery: target.delivery)

    get members_absences_path

    assert_response :success
    assert_select ".pane--notice", count: 0
  end
end
