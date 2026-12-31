# frozen_string_literal: true

# Encapsulates delivery logic for Newsletter.
#
# Extracts the MailDelivery integration: querying deliveries, creating
# tracking records, and building the mailer message for ProcessJob.
#
# Shares the `build_mail_for(member, email:)` interface with
# MailTemplate::Delivery so MailDelivery can delegate uniformly.
class Newsletter
  module Delivery
    extend ActiveSupport::Concern

    class NotEligibleError < StandardError; end

    included do
      before_destroy :destroy_mail_deliveries!
    end

    class_methods do
      def deliveries_for(member)
        MailDelivery
          .newsletters
          .processed
          .where(member: member)
          .includes(:source_newsletter)
          .order(created_at: :desc)
      end
    end

    # Extra **kwargs match the shared build_mail_for interface.
    def build_mail_for(member, email:, **)
      NewsletterMailer.with(
        tag: tag,
        from: from.presence,
        member: member,
        subject: subject(member.language).to_s,
        template_contents: template_contents,
        blocks: relevant_blocks,
        signature: signature_without_fallback(member.language),
        attachments: attachments.to_a,
        to: email
      ).newsletter_email
    end

    def mail_deliveries
      MailDelivery.for_mailable(self)
    end

    def members
      Member.where(id: mail_deliveries.select(:member_id)).distinct
    end

    def mail_delivery_emails
      MailDelivery::Email
        .joins(:mail_delivery)
        .merge(MailDelivery.for_mailable(self))
    end

    def processing_delivery?
      mail_deliveries.processing.exists?
    end

    # Returns the deliverable email addresses for the given member.
    # Newsletters exclude discarded members and any active suppression
    # (outbound or broadcast/unsubscribed).
    # Shares the same interface as MailTemplate::Delivery#recipients_for.
    def recipients_for(member)
      return [] if member.discarded?

      emails = member.emails_array
      return [] if emails.empty?

      suppressed = EmailSuppression.active.where(email: emails.map(&:downcase)).pluck(:email).to_set
      emails.reject { |email| suppressed.include?(email.downcase) }
    end

    def save_draft_deliveries!
      return if sent?

      create_deliveries!(draft: true)
    end

    # Returns recent MailDelivery records where the member now has
    # email addresses that were not included in the original delivery.
    # Used by the admin UI to link to individual deliveries.
    def deliveries_with_missing_emails
      recent = mail_deliveries
        .where.not(state: :draft)
        .where("created_at > ?", MailDelivery::MISSING_EMAILS_ALLOWED_PERIOD.ago)
        .includes(:member, :emails)
        .to_a
      recent.each { |d| d.preload_source!(self) }
      recent.select { |d| d.missing_emails.any? }
    end

    # Returns [ member, emails ] pairs for current audience members who have
    # no MailDelivery for this newsletter and have at least one deliverable email.
    def missing_delivery_members
      return [] unless missing_delivery_emails_allowed?

      delivered_member_ids = mail_deliveries.pluck(:member_id).to_set
      candidates = audience_segment.members
        .uniq(&:id)
        .reject { |member| delivered_member_ids.include?(member.id) }
      return [] if candidates.empty?

      candidate_emails = candidates.flat_map(&:emails_array).map(&:downcase).uniq
      return [] if candidate_emails.empty?

      suppressed = EmailSuppression.active.where(email: candidate_emails).pluck(:email).to_set
      candidates
        .sort_by { |member| member.name.to_s.downcase }
        .filter_map { |member|
          emails = member.emails_array.reject { |email| suppressed.include?(email.downcase) }
          [ member, emails ] if emails.any?
        }
    end

    def deliver_missing_member!(member)
      with_lock do
        raise NotEligibleError, "Missing delivery emails not allowed" unless missing_delivery_emails_allowed?
        raise NotEligibleError, "Member already has a delivery" if mail_deliveries.exists?(member: member)

        audience_member = audience_segment.members.find { |m| m.id == member.id }
        raise NotEligibleError, "Member not in audience" unless audience_member

        emails = recipients_for(audience_member)
        raise NotEligibleError, "Member has no deliverable emails" if emails.empty?

        MailDelivery.deliver!(
          member: audience_member,
          mailable: self,
          action: "newsletter",
          recipients: emails)
      end
    end

    private

    def destroy_mail_deliveries!
      ids = mail_deliveries.pluck(:id)
      MailDelivery::Email.where(mail_delivery_id: ids).delete_all
      MailDelivery.where(id: ids).delete_all
    end

    def create_deliveries!(draft:)
      transaction do
        existing_ids = mail_deliveries.pluck(:id)
        MailDelivery::Email.where(mail_delivery_id: existing_ids).delete_all
        MailDelivery.where(id: existing_ids).delete_all
        MailDelivery.deliver_all!(
          members: audience_segment.members,
          mailable: self,
          action: "newsletter",
          draft: draft)
      end
    end
  end
end
