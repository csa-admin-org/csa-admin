# frozen_string_literal: true

class Newsletter < ApplicationRecord
  include TranslatedAttributes
  include Auditable
  include Liquidable
  include HasAttachments
  include Delivery

  MAXIMUM_HTML_BODY_SIZE = 100.kilobytes

  translated_attributes :audience_name
  translated_attributes :signature
  translated_attributes :subject, required: true

  audited_attributes :sent_at, :scheduled_at

  belongs_to :template,
    class_name: "Newsletter::Template",
    foreign_key: "newsletter_template_id"
  has_many :blocks, class_name: "Newsletter::Block", dependent: :destroy
  has_one :publication, class_name: "Newsletter::Publication", dependent: :destroy

  accepts_nested_attributes_for :blocks, allow_destroy: true

  scope :draft, -> { where(sent_at: nil, scheduled_at: nil) }
  scope :scheduled, -> { where(sent_at: nil).where.not(scheduled_at: nil) }
  scope :schedulable, -> { scheduled.where(scheduled_at: ..Time.current) }
  scope :sent, -> { where.not(sent_at: nil) }
  scope :segment_eq, ->(id) { where(audience: "segment_id::#{id}") if id.present? }

  def self.ransackable_scopes(_auth_object = nil)
    super + %i[segment_eq subject_cont]
  end

  validates :audience, presence: true
  validate :subjects_must_be_valid
  validate :at_least_one_block_must_be_present
  validate :public_projection_must_be_valid, if: :validate_public_projection?
  validates :scheduled_at,
    date: { after: proc { Date.current } },
    allow_nil: true,
    if: :scheduled_at_changed?
  validates :from, format: {
    with: ->(n) { /.*@#{Current.org.domain}\z/ },
    allow_nil: true
  }
  validate :html_body_must_not_exceed_maximum_size

  before_save :set_audience_names
  after_save_commit :save_draft_deliveries!

  def from=(value)
    self[:from] = value.presence
  end

  def display_name
    subject
  end

  def tag
    "newsletter-#{id}"
  end

  def state
    if processing_delivery?
      "processing"
    elsif sent?
      "sent"
    elsif scheduled?
      "scheduled"
    else
      "draft"
    end
  end

  def draft?
    state == "draft"
  end

  def scheduled?
    scheduled_at?
  end

  def unschedule!
    update_columns(scheduled_at: nil)
  end

  def audience_segment
    @audience_segment ||= Audience::Segment.parse(audience)
  end

  def audience_name
    if sent?
      audience_name_with_fallback.html_safe
    else
      Audience.name(audience_segment).html_safe
    end
  end

  def signatures
    self[:signatures].presence || Current.org.email_signatures
  end

  def sent?
    sent_at?
  end

  def sent_by
    audits.find_change_of(:sent_at, from: nil)&.actor
  end

  def template_contents
    if sent?
      super
    else
      template.liquid_data_preview_yamls = liquid_data_preview_yamls
      template.snapshot_contents
    end
  end

  def send!
    raise "Already sent!" if sent?

    transaction do
      self[:liquid_data_preview_yamls] = liquid_data_preview_yamls
      set_audience_names
      self.template_contents = template.snapshot_contents
      self.scheduled_at = nil
      self.sent_at = Time.current
      save!
      create_publication_if_needed!
      create_deliveries!(draft: false)
    end
  end

  def public_projection(locale: nil)
    PublicProjection.new(self, locale: locale)
  end

  def can_withdraw_publication?
    publication.present? && !publication.withdrawn?
  end

  def withdraw_publication!
    publication&.withdraw!
  end

  def mail_preview(locale)
    preview_params = {
      template: template,
      subject: subject(locale).to_s,
      blocks: relevant_blocks,
      signature: signature_without_fallback(locale),
      locale: locale
    }
    if sent? && self[:template_contents].present?
      preview_params[:template_contents] = self[:template_contents]
      preview_params[:use_preview_data] = true
      template.liquid_data_preview_yamls = self[:liquid_data_preview_yamls]
    else
      template.liquid_data_preview_yamls = liquid_data_preview_yamls
    end
    mailer_preview.call(email_method, **preview_params).html_part.body.encoded
  rescue => e
    e.message
  end

  def liquid_data_preview_yamls=(hash)
    @liquid_data_preview_yamls = nil
    @liquid_data_previews = hash.map { |locale, yaml|
      data = begin
        YAML.load("---\n#{yaml}")
      rescue
      end
      [ locale, data ]
    }.to_h
  end

  def liquid_data_preview_yamls
    @liquid_data_preview_yamls ||= Current.org.languages.map { |locale|
      data = @liquid_data_previews&.dig(locale)
        || I18n.with_locale(locale) { Liquid::DataPreview.for(self) }
      [ locale, data.to_yaml(line_width: -1).gsub("---\n", "") ]
    }.to_h
  end

  def liquid_data_preview
    unless @liquid_data_previews
      self.liquid_data_preview_yamls = liquid_data_preview_yamls
    end
    @liquid_data_previews&.dig(I18n.locale.to_s)
  end

  def mailer_preview; NewsletterMailerPreview end
  def email_method; :newsletter_email end

  def relevant_blocks
    @relevant_blocks ||= blocks_for([ template ])
  end

  def blocks
    @blocks ||= blocks_for(
      Newsletter::Template.includes(
        body_blocks: Current.org.languages.map { |l| :"rich_text_content_#{l}" }
      )
    )
  end

  def can_destroy?
    !sent?
  end

  def can_update?
    !sent?
  end

  def can_send_email?
    !sent? && audience_segment.emails.size.positive?
  end

  def missing_delivery_emails_allowed?
    sent? && sent_at > MailDelivery::MISSING_EMAILS_ALLOWED_PERIOD.ago
  end

  def show_missing_delivery_emails?
    missing_delivery_emails_allowed? &&
      (deliveries_with_missing_emails.any? || missing_delivery_members.any?)
  end

  private

  def blocks_for(templates)
    newsletter_blocks = association(:blocks).load_target

    templates.flat_map(&:blocks).map do |template_block|
      if block = newsletter_blocks.find { |b| b.block_id == template_block.block_id }
        template_block.contents = block.contents
        template_block.id = block.id if template_block.template_id == newsletter_template_id
      end
      template_block
    end
  end

  def subjects_must_be_valid
    validate_liquid(:subjects)
    validate_html(:subjects)
  end

  def at_least_one_block_must_be_present
    if relevant_blocks.empty?
      errors.add(:blocks, :empty) unless template&.ordered_blocks&.any?(&:any_contents?)
    elsif relevant_blocks.none?(&:any_contents?)
      errors.add(:blocks, :empty)
    end
  end

  def html_body_must_not_exceed_maximum_size
    Current.org.languages.each do |locale|
      html_body = mail_preview(locale)
      if html_body.bytesize > MAXIMUM_HTML_BODY_SIZE
        errors.add(:base, :html_body_too_large)
        break
      end
    end
  end

  def set_audience_names
    Current.org.languages.each do |locale|
      I18n.with_locale(locale) do
        self.send "audience_name_#{locale}=", Audience.name(audience_segment)
      end
    end
  end

  def validate_public_projection?
    !sent? && template&.feed_enabled?
  end

  def public_projection_must_be_valid
    Current.org.languages.each do |locale|
      public_projection(locale: locale).payload
    end
  rescue PublicProjection::Error
    errors.add(:base, :public_projection_invalid)
  end

  def create_publication_if_needed!
    return unless template.feed_enabled?

    # Fail closed: feed-enabled templates must project safely (raises PublicProjection::Error).
    Publication.create_from_newsletter!(self)
  end
end
