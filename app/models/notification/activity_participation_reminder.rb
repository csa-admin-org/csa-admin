# frozen_string_literal: true

class Notification::ActivityParticipationReminder < Notification::Base
  mail_template :activity_participation_reminder

  def notify
    return unless Current.org.feature?("activity")

    ActivityParticipationGroup.group(eligible_participations).each do |group|
      deliver(activity_participation_ids: group.ids)
      now = Time.current
      group.update_columns(latest_reminder_sent_at: now, updated_at: now)
    end
  end

  private

  def eligible_participations
    delay_in_days = MailTemplate.delay_in_days_for("activity_participation_reminder")
    ActivityParticipation
      .future
      .includes(:activity, :member)
      .select { |participation| participation.reminderable?(delay_in_days: delay_in_days) }
      .select(&:can_send_email?)
  end
end
