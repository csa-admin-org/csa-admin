# frozen_string_literal: true

require "test_helper"

class ActivityParticipationGroupTest < ActiveSupport::TestCase
  test "groups similar activity participations together" do
    activity1 = activities(:harvest)
    activity2 = activities(:harvest_afternoon)
    date = activity1.date
    activity3 = create_activity(date: date, start_time: "11:00", end_time: "12:00", description_en: "Picking vegetables")
    activity4 = create_activity(date: date, start_time: "12:00", end_time: "13:00", description_en: "Picking vegetables")

    part1 = activity_participations(:john_harvest)
    part2 = ActivityParticipation.create!(member: members(:john), activity: activity2, participants_count: 2, state: "pending", admins_notified_at: "2024-06-01")
    part3 = ActivityParticipation.create!(member: members(:john), activity: activity3, participants_count: 2, state: "pending", admins_notified_at: "2024-06-01")
    part4 = ActivityParticipation.create!(member: members(:john), activity: activity4, participants_count: 2, state: "pending", admins_notified_at: "2024-06-01")

    groups = ActivityParticipationGroup.group([ part1, part2, part3, part4 ])
    group = groups.first

    assert_equal "8:30-12:00, 11:00-13:00, 13:30-17:00", group.activity.period
    assert_equal activity1.date, group.activity.date
    assert_equal 2, group.participants_count
    assert_equal members(:john), group.member
    assert_equal [ activity1.id, activity2.id ], group.activity_id
  end

  test "merges contiguous periods and separates non-contiguous periods" do
    date = Date.new(2024, 7, 1)
    a1 = create_activity(date: date, start_time: "08:30", end_time: "10:30", description_en: "Weeding")
    a2 = create_activity(date: date, start_time: "10:30", end_time: "12:00", description_en: "Weeding")
    a3 = create_activity(date: date, start_time: "14:00", end_time: "16:00", description_en: "Weeding")

    p3 = ActivityParticipation.create!(member: members(:john), activity: a3, participants_count: 1)
    p1 = ActivityParticipation.create!(member: members(:john), activity: a1, participants_count: 1)
    p2 = ActivityParticipation.create!(member: members(:john), activity: a2, participants_count: 1)

    group = ActivityParticipationGroup.group([ p3, p1, p2 ]).sole

    assert_equal "8:30-12:00, 14:00-16:00", group.activity.period
    assert_equal a1.start_time, group.activity.start_time
    assert_equal a3.end_time, group.activity.end_time
    assert_equal [ p1.id, p2.id, p3.id ], group.ids
    assert_equal [ a1.id, a3.id ], group.activity_id
  end

  test "single participation group returns unique activity_id" do
    part = activity_participations(:jane_harvest)
    group = ActivityParticipationGroup.group([ part ]).sole

    assert_equal [ part.activity_id ], group.activity_id
    assert_equal [ part.id ], group.ids
    assert_equal part.note, group.note
    assert group.note?
    assert_equal part.carpooling_phone, group.carpooling_phone
    assert_equal part.carpooling_city, group.carpooling_city
  end

  test "separates groups when signature attributes diverge" do
    base = activities(:harvest)
    date = base.date
    same_attrs = {
      date: date,
      start_time: "13:30",
      end_time: "17:00",
      title_en: base.title_en,
      place_en: base.place_en,
      place_url_en: base.place_url_en,
      description_en: base.description_en
    }

    diff_title = create_activity(**same_attrs, title_en: "Different title")
    diff_place = create_activity(**same_attrs, place_en: "Greenhouse")
    diff_place_url = create_activity(**same_attrs, place_url_en: "https://other.example.com")
    diff_description = create_activity(**same_attrs, description_en: "Planting")
    diff_date = create_activity(**same_attrs, date: date + 1.day)

    john = members(:john)
    jane = members(:jane)
    p_base = activity_participations(:john_harvest)
    p_other_member = ActivityParticipation.create!(member: jane, activity: activities(:harvest_afternoon), participants_count: 2)
    p_other_count = ActivityParticipation.create!(member: john, activity: activities(:harvest_afternoon), participants_count: 1)
    p_diff_title = ActivityParticipation.create!(member: john, activity: diff_title, participants_count: 2)
    p_diff_place = ActivityParticipation.create!(member: john, activity: diff_place, participants_count: 2)
    p_diff_url = ActivityParticipation.create!(member: john, activity: diff_place_url, participants_count: 2)
    p_diff_desc = ActivityParticipation.create!(member: john, activity: diff_description, participants_count: 2)
    p_diff_date = ActivityParticipation.create!(member: john, activity: diff_date, participants_count: 2)

    groups = ActivityParticipationGroup.group([
      p_base,
      p_other_member,
      p_other_count,
      p_diff_title,
      p_diff_place,
      p_diff_url,
      p_diff_desc,
      p_diff_date
    ])

    assert_equal 8, groups.size
  end

  test "validated? and rejected? reflect all participations in the group" do
    p1 = activity_participations(:john_harvest)
    p2 = ActivityParticipation.create!(
      member: members(:john),
      activity: activities(:harvest_afternoon),
      participants_count: 2,
      state: "pending")

    group = ActivityParticipationGroup.new([ p1, p2 ])
    assert_not group.validated?
    assert_not group.rejected?

    p1.update_columns(state: "validated", validated_at: Time.current)
    assert_not ActivityParticipationGroup.new([ p1, p2 ]).validated?

    p2.update_columns(state: "validated", validated_at: Time.current)
    assert ActivityParticipationGroup.new([ p1, p2 ]).validated?

    p1.update_columns(state: "rejected", rejected_at: Time.current, validated_at: nil)
    assert_not ActivityParticipationGroup.new([ p1, p2 ]).rejected?

    p2.update_columns(state: "rejected", rejected_at: Time.current, validated_at: nil)
    assert ActivityParticipationGroup.new([ p1, p2 ]).rejected?
  end

  test "touch updates timestamps on all participations in the group" do
    p1 = activity_participations(:john_harvest)
    p2 = ActivityParticipation.create!(
      member: members(:john),
      activity: activities(:harvest_afternoon),
      participants_count: 2)

    group = ActivityParticipationGroup.new([ p1, p2 ])

    freeze_time do
      group.touch(:latest_reminder_sent_at)
      assert_equal Time.current, p1.reload.latest_reminder_sent_at
      assert_equal Time.current, p2.reload.latest_reminder_sent_at
    end
  end
end
