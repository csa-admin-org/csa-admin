# frozen_string_literal: true

module Support
  class Ticket < ApplicationRecord
    self.table_name = "support_tickets"

    PRIORITY_ICONS = { medium: "❗️", high: "‼️" }
    INBOUND_DOMAIN = "support.csa-admin.org"
    CONVERT_PAIR_GAP = 30.seconds

    include HasAttachments
    has_rich_text :html

    enum :priority, %i[normal medium high], validate: true

    belongs_to :admin, optional: true
    has_many :messages, class_name: "Support::Message",
      foreign_key: :ticket_id, dependent: :destroy, inverse_of: :ticket
    has_one :last_message, -> { order(id: :desc) },
      class_name: "Support::Message", foreign_key: :ticket_id

    scope :waiting, -> {
      where(<<~SQL.squish)
        #{last_message_sql(:author)} = 'admin'
        AND (
          support_tickets.replied_at IS NULL
          OR #{last_message_sql(:created_at)} > support_tickets.replied_at
        )
      SQL
    }
    scope :replied, -> {
      where(<<~SQL.squish)
        #{last_message_sql(:author)} = 'support'
        OR (
          support_tickets.replied_at IS NOT NULL
          AND #{last_message_sql(:created_at)} <= support_tickets.replied_at
        )
      SQL
    }
    scope :ordered_by_last_activity, -> { order(last_activity_at: :desc) }
    scope :last_activity_at_gteq, ->(date) {
      return all if date.blank?

      where(last_activity_at: date.to_date.beginning_of_day..)
    }
    scope :last_activity_at_lteq, ->(date) {
      return all if date.blank?

      where(last_activity_at: ..date.to_date.end_of_day)
    }
    scope :text_cont, ->(q) {
      return all if q.blank?

      pattern = "%#{sanitize_sql_like(q)}%"
      left_joins(messages: :rich_text_html).where(
        "support_tickets.subject LIKE :q OR support_messages.body LIKE :q OR action_text_rich_texts.body LIKE :q",
        q: pattern).distinct
    }

    def self.ransackable_scopes(_auth_object = nil)
      %i[text_cont last_activity_at_gteq last_activity_at_lteq]
    end

    attr_accessor :skip_opening_message

    validates :subject, presence: true
    validates :content, presence: true
    validates :token, presence: true, uniqueness: true,
      format: { with: /\A[0-9a-f]{8}\z/ }

    before_validation :assign_token, on: :create
    before_validation :assign_last_activity_at, on: :create
    before_validation :sync_content_from_html, on: :create
    after_create :ensure_opening_message

    def subject_decorated
      "🛟#{priority_mark} #{subject}"
    end

    def subject_with_priority
      mark = priority_mark
      mark ? "#{subject} #{mark}" : subject
    end

    def priority_mark
      PRIORITY_ICONS[priority.to_sym]
    end

    def to_param
      token
    end

    def display_title
      subject_with_priority
    end

    def state
      if waiting?
        "waiting"
      elsif replied?
        "replied"
      end
    end

    def context_path
      return if context.blank?

      uri = URI.parse(context)
      return context unless uri.is_a?(URI::HTTP) && uri.path.present?

      [ uri.path, uri.query ].compact.join("?")
    rescue URI::InvalidURIError
      context
    end

    def inbound_email
      "ticket-#{token}-#{Tenant.current}@#{INBOUND_DOMAIN}"
    end

    def inbound_address
      email_address_with_name(inbound_email, "CSA Admin")
    end

    def show_url
      Rails.application.routes.url_helpers.support_ticket_url(
        self,
        **Tenant.local_url_options(Tenant.admin_host))
    end

    def participants
      admins = []
      admins << admin if admin
      admins.concat(messages.where(author: "admin").filter_map(&:admin))
      admins.uniq
    end

    def wrap_emails_for(message)
      participants.filter_map(&:email).map(&:downcase).uniq -
        Array(message.hop_email&.downcase)
    end

    # Pre-fix converts stored the original email's files on the support reply
    # that was inserted with the opening admin message.
    def convert_pair
      opening, reply = messages.to_a.select(&:persisted?).sort_by(&:id).first(2)
      return unless opening&.author_admin? && reply&.author_support?
      return unless opening.rfc_message_id.blank?
      return unless opening.created_at && reply.created_at
      return unless (reply.created_at - opening.created_at).abs <= CONVERT_PAIR_GAP

      [ opening, reply ]
    end

    def ping_address
      Rails.app.creds.option(:support_email).presence
    end

    def ping_from
      email_address_with_name(
        "#{priority}@#{INBOUND_DOMAIN}",
        "CSA Admin 🛟#{priority_mark}")
    end

    def waiting?
      last_message&.author_admin? && !marked_as_replied?
    end

    def replied?
      last_message&.author_support? || marked_as_replied?
    end

    def marked_as_replied?
      replied_at.present? && last_message.present? && last_message.created_at <= replied_at
    end

    def mark_as_replied!(at: Time.current)
      attrs = { replied_at: at }
      attrs[:last_activity_at] = at if last_activity_at.blank? || last_activity_at < at
      update!(attrs)
    end

    def bump_last_activity!(at)
      return if last_activity_at && last_activity_at >= at

      update_column(:last_activity_at, at)
    end

    def self.ingest_inbound(payload, address)
      inbound = Support::Inbound.parse(payload)
      if address.convert?
        convert_inbound(inbound)
      else
        ticket = find_by(token: address.token)
        return unless ticket

        ticket.append_inbound(inbound)
      end
    end

    def self.convert_inbound(inbound)
      unless Support::InboundAddress.operator_email?(inbound.from)
        raise Support::Inbound::RejectedSender, inbound.from
      end

      rfc_id = inbound.rfc_message_id
      return if rfc_id.present? && Support::Message.exists?(rfc_message_id: rfc_id)
      return if inbound.blank? && inbound.attachments.blank?

      matched_admin = Admin.with_email(inbound.original_from).first if inbound.original_from
      if matched_admin.blank? && (inbound.original.present? || inbound.original_from.present?)
        raise Support::Inbound::UnmatchedAdmin, inbound.original_from
      end

      ticket = new(
        subject: inbound.subject,
        content: inbound.content,
        priority: :normal,
        admin: matched_admin,
        skip_opening_message: true)
      transaction do
        ticket.save!
        original_parts, reply_parts = Support::InboundAttachments.split_convert(
          inbound.attachments,
          original_html: inbound.original.html,
          reply_html: inbound.reply.html,
          quoted: inbound.original.present?)
        if inbound.original.present?
          ticket.persist_inbound_message(
            author: "admin",
            admin: matched_admin,
            body: inbound.original.body,
            html: inbound.original.html,
            rfc_message_id: nil,
            skip_notify: true,
            attachments: original_parts)
        end
        if inbound.reply.present? || reply_parts.present?
          ticket.persist_inbound_message(
            author: "support",
            body: inbound.reply.body,
            html: inbound.reply.html,
            rfc_message_id: rfc_id,
            attachments: reply_parts,
            form_nudge: true)
        end
      end
      ticket
    end

    def append_inbound(inbound)
      rfc_id = inbound.rfc_message_id
      return if rfc_id.present? && Support::Message.exists?(rfc_message_id: rfc_id)

      author, admin = inbound_author(inbound.from)
      raise Support::Inbound::UnknownSender, inbound.from unless author
      return if inbound.reply.blank? && inbound.attachments.blank?

      persist_inbound_message(
        author: author,
        admin: admin,
        body: inbound.reply.body,
        html: inbound.reply.html,
        rfc_message_id: rfc_id,
        attachments: inbound.attachments)
    end

    def persist_inbound_message(
      author:, body:, rfc_message_id:, attachments: nil, admin: nil,
      html: nil, skip_notify: false, form_nudge: false)
      body = Support::Utf8.repair(body.to_s)
      html = Support::Utf8.repair(html.to_s).presence
      plain = body.presence || ActionText::Content.new(html.to_s).to_plain_text.presence
      plain ||= "—" if html.to_s.match?(/<img|action-text-attachment|figure/i)
      plain ||= "—" if attachments.present?
      return if plain.blank?

      message = messages.build(
        author: author,
        admin: admin,
        body: plain,
        via: :inbound,
        rfc_message_id: rfc_message_id)
      message.skip_notify = true if skip_notify
      message.form_nudge = true if form_nudge
      rewritten = message.attach_inbound(attachments, html: html)
      # A blank rewrite must not fall back to cid images. Action Text would
      # store the img and drop the cid src.
      message.html = rewritten.presence if html.present? || rewritten.present?
      message.save!
      message
    end

    class << self
      def last_message_sql(column)
        unless column.in?(%i[author created_at])
          raise ArgumentError, "unsupported last message column: #{column}"
        end

        <<~SQL.squish
          (SELECT #{column} FROM support_messages
           WHERE support_messages.ticket_id = support_tickets.id
           ORDER BY id DESC LIMIT 1)
        SQL
      end

      def webhook_url
        Rails.application.credentials.dig(:support, :ticket_webhook, :url).presence
      end

      def webhook_authorization
        value = Rails.application.credentials.dig(:support, :ticket_webhook, :authorization).presence
        return unless value

        value.start_with?("Bearer ") ? value : "Bearer #{value}"
      end

      def postmark_server_token
        Rails.application.credentials.dig(:support, :postmark, :server_token).presence
      end

      def inbound_webhook_password
        Rails.application.credentials.dig(:support, :postmark, :inbound_webhook_password).presence
      end

      def inbound_subject(subject)
        cleaned = subject.to_s.sub(/\A(re|fwd|fw|tr|aw):\s*/i, "").strip
        cleaned.presence || "Support"
      end
    end

    private

    def assign_last_activity_at
      self.last_activity_at ||= Time.current
    end

    def assign_token
      return if token.present?

      self.token = loop do
        candidate = SecureRandom.hex(4)
        break candidate unless self.class.exists?(token: candidate)
      end
    end

    def sync_content_from_html
      return if content.present? || html.blank?

      self.content = html.to_plain_text
    end

    def ensure_opening_message
      return if skip_opening_message
      return if messages.exists?

      files = attachments.to_a
      message = messages.build(
        author: "admin",
        admin: admin,
        body: content,
        via: :app)
      message.html = html.body if html.present?
      files.each { |attachment| attachment.attachable = message }
      message.attachments = files
      message.save!
      html.destroy if html.present?
      attachments.reset
    end

    def inbound_author(from)
      return unless from.present?

      if Support::InboundAddress.operator_email?(from)
        [ "support", nil ]
      elsif (matched = Admin.with_email(from).first)
        [ "admin", matched ]
      elsif admin && organization_email?(from)
        [ "admin", admin ]
      end
    end

    # Shared mailbox (org email / default From), not a person. Attribute the
    # reply to the admin already on the ticket.
    def organization_email?(from)
      addresses = [ Current.org&.email, Current.org&.email_default_from ]
      canonical = Support::InboundAddress.canonical_local(from)
      addresses.compact_blank.any? { |address|
        Support::InboundAddress.canonical_local(address) == canonical
      }
    end

    def email_address_with_name(email, name)
      ActionMailer::Base.email_address_with_name(email, name)
    end
  end
end
