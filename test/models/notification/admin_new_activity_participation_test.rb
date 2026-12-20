# frozen_string_literal: true

require "test_helper"

class Notification::AdminNewActivityParticipationTest < ActiveSupport::TestCase
  def create_participation(attributes = {})
    activity = activities(:harvest)
    attributes[:member] ||= create_member
    attributes[:created_at] ||= 10.minutes.ago
    ActivityParticipation.create!(activity: activity, **attributes)
  end

  test "notify sends emails to admins for new participations" do
    admin = admins(:ultra)
    admin.update(notifications: [ "new_activity_participation" ])

    member = create_member(emails: "anybody@doe.com")
    p1 = create_participation(member: member, activity: activities(:harvest))
    p2 = create_participation(member: member, activity: activities(:harvest_afternoon))
    create_participation(session: sessions(:ultra))
    create_participation(created_at: 2.days.ago)
    create_participation(admins_notified_at: Date.current)

    assert_difference -> { AdminMailer.deliveries.size }, 1 do
      Notification::AdminNewActivityParticipation.notify
      perform_enqueued_jobs
    end

    mail = AdminMailer.deliveries.last
    assert_equal "New participation in a ½ day", mail.subject
    assert_includes mail.html_part.body, "Schedule:</strong> 8:30-12:00, 13:30-17:00"
    assert_equal [ admin.email ], mail.to
    assert_nil mail.reply_to

    assert p1.reload.admins_notified_at?
    assert p2.reload.admins_notified_at?
  end

  test "notify sends email only for participations with note" do
    admin = admins(:ultra)
    admin.update(notifications: [ "new_activity_participation_with_note" ])

    member = create_member(emails: "anybody@doe.com")
    create_participation(activity: activities(:harvest))
    p = create_participation(
      member: member,
      activity: activities(:harvest),
      carpooling: true,
      carpooling_phone: "+41 79 123 45 67",
      carpooling_city: "Somwhere",
      note: "A great note!")

    assert_difference -> { AdminMailer.deliveries.size }, 1 do
      Notification::AdminNewActivityParticipation.notify
      perform_enqueued_jobs
    end

    mail = AdminMailer.deliveries.last
    assert_equal "New participation in a ½ day", mail.subject
    assert_includes mail.html_part.body, "Carpooling"
    assert_includes mail.html_part.body, "A great note!"
    assert_equal [ admin.email ], mail.to
    assert_equal [ "anybody@doe.com" ], mail.reply_to

    assert p.reload.admins_notified_at.present?
  end

  test "notify sets reply_to with session email and member emails when note is present" do
    admin = admins(:ultra)
    admin.update(notifications: [ "new_activity_participation" ])

    member = create_member(emails: "member@doe.com")
    session = Session.create!(
      member: member,
      email: "session@doe.com",
      user_agent: "Test",
      remote_addr: "127.0.0.1")
    create_participation(
      member: member,
      session: session,
      activity: activities(:harvest),
      note: "A note with session!")

    assert_difference -> { AdminMailer.deliveries.size }, 1 do
      Notification::AdminNewActivityParticipation.notify
      perform_enqueued_jobs
    end

    mail = AdminMailer.deliveries.last
    assert_equal [ "session@doe.com", "member@doe.com" ], mail.reply_to
  end

  test "notify stamps admins_notified_at without updating memberships" do
    admin = admins(:ultra)
    admin.update(notifications: [ "new_activity_participation" ])

    participation = create_participation(
      member: members(:john),
      activity: activities(:harvest_afternoon))

    queries = capture_sql { Notification::AdminNewActivityParticipation.notify }

    assert participation.reload.admins_notified_at?
    assert_empty queries.grep(/\AUPDATE "memberships"/)
  end

  private

  def capture_sql
    queries = []
    callback = ->(*, payload) { queries << payload[:sql] }
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") { yield }
    queries
  end
end
