# frozen_string_literal: true

class MailTemplate < ApplicationRecord
  include TranslatedAttributes
  include TranslatedRichTexts
  include Auditable
  include Liquidable
  include Delivery

  MEMBER_TITLES = %w[
    member_validated
    member_activated
    member_shop_depot_activated
  ].freeze
  PRICE_REDUCTION_TITLES = %w[
    price_reduction_card_expiring
  ].freeze
  MEMBERSHIP_TITLES = %w[
    membership_renewal
    membership_renewal_reminder
    absence_included_reminder
  ].freeze
  BASKET_TITLES = %w[
    basket_initial
    basket_final
    basket_first
    basket_last
    basket_second_last_trial
    basket_last_trial
  ].freeze

  ABSENCE_TITLES = %w[
    absence_created
    absence_baskets_shifted
  ].freeze
  ACTIVITY_PARTICIPATION_TITLES = %w[
    activity_participation_reminder
    activity_participation_validated
    activity_participation_rejected
  ].freeze
  BIDDING_ROUND_TITLES = %w[
    bidding_round_opened
    bidding_round_opened_reminder
    bidding_round_completed
    bidding_round_failed
  ].freeze
  INVOICE_TITLES = %w[
    invoice_created
    invoice_cancelled
    invoice_overdue_notice
  ].freeze
  SEPA_MANDATE_TITLES = %w[
    sepa_mandate_confirmation
  ].freeze
  BILLING_SCOPES = %w[invoice sepa_mandate].freeze
  SCOPE_TITLES = {
    "member" => MEMBER_TITLES,
    "price_reduction" => PRICE_REDUCTION_TITLES,
    "membership" => MEMBERSHIP_TITLES,
    "basket" => BASKET_TITLES,
    "absence" => ABSENCE_TITLES,
    "activity_participation" => ACTIVITY_PARTICIPATION_TITLES,
    "bidding_round" => BIDDING_ROUND_TITLES,
    "invoice" => INVOICE_TITLES,
    "sepa_mandate" => SEPA_MANDATE_TITLES
  }.freeze
  TITLE_SCOPE_MAP = SCOPE_TITLES.each_with_object({}) { |(scope, titles), map|
    titles.each { |t| map[t] = scope }
  }.freeze
  TITLES = SCOPE_TITLES.values.flatten.freeze
  ALWAYS_ACTIVE_TITLES = %w[
    invoice_created
    absence_included_reminder
    activity_participation_reminder
  ].freeze
  # Historical migration 20260925120000 reads this constant.
  CARD_EXPIRING_REMIND_BEFORE_DAYS = 30
  DELAY_DEFAULTS = {
    "price_reduction_card_expiring" => CARD_EXPIRING_REMIND_BEFORE_DAYS,
    "membership_renewal_reminder" => 14,
    "bidding_round_opened_reminder" => 7,
    "invoice_overdue_notice" => 35,
    "absence_included_reminder" => 28,
    "activity_participation_reminder" => 3
  }.freeze
  ZERO_DELAY_TITLES = %w[price_reduction_card_expiring].freeze
  ACTIVE_BY_DEFAULT_TITLES = ALWAYS_ACTIVE_TITLES + %w[
    invoice_overdue_notice
    bidding_round_opened
    bidding_round_completed
    bidding_round_failed
    sepa_mandate_confirmation
    price_reduction_card_expiring
  ]
  TITLES_WITH_DELIVERY_CYCLES_SCOPE = BASKET_TITLES.freeze

  audited_attributes :subjects

  translated_attributes :subject, required: true
  translated_rich_texts :content, required: true

  prepend(Module.new do
    Rails.application.config.i18n.available_locales.each do |locale|
      define_method("content_#{locale}") do
        rich_text = public_send("rich_text_content_#{locale}")
        if rich_text.nil? && persisted? && title.in?(MailTemplate::TITLES)
          ActionText::RichText.new(
            name: "content_#{locale}",
            body: LiquidErb.render("mail_templates/#{title}", locale: locale.to_s)
          )
        else
          super()
        end
      end

      define_method("content_#{locale}=") do |str|
        if str.is_a?(String)
          normalized = normalize_content(str)
          (@raw_contents ||= {})[locale.to_s] = normalized
          super(normalized)
        else
          @raw_contents&.delete(locale.to_s)
          super(str)
        end
      end
    end
  end)
  validates :title,
    presence: true,
    inclusion: { in: TITLES },
    uniqueness: true
  validates :delivery_cycle_ids, presence: true, if: :active?
  validates :delay_in_days,
    numericality: { only_integer: true, greater_than_or_equal_to: 0 },
    if: :zero_delay?
  validates :delay_in_days,
    numericality: { only_integer: true, greater_than_or_equal_to: 1 },
    if: :positive_delay?
  validate :subjects_must_be_valid, :contents_must_be_valid

  before_validation :set_delay_in_days, if: :delay?
  after_initialize :set_defaults

  scope :active, -> { where(active: true) }
  scope :inactive, -> { where(active: false) }
  SCOPE_TITLES.each do |name, titles|
    scope name, -> { where(title: titles) }
  end
  scope :billing, -> { where(title: INVOICE_TITLES + SEPA_MANDATE_TITLES) }

  def self.active_template(title)
    active.find_by(title: title)
  end

  def self.active_template?(title)
    active.exists?(title: title)
  end

  def self.delay_in_days_for(title)
    record = find_by(title: title)
    return DELAY_DEFAULTS.fetch(title) unless record

    record.delay_in_days
  end

  def self.create_all!
    TITLES.each do |title|
      find_or_create_by!(title: title)
    end
  end

  def mail(**args)
    args[:template] = self
    mailer.with(**args).send(email_method)
  end

  def mail_preview(locale)
    ensure_liquid_data_previews
    mailer_preview.call(email_method,
      template: self,
      locale: locale
    ).html_part.body.encoded
  rescue => e
    e.message
  end

  def liquid_data_preview_yamls=(hash)
    @liquid_data_previews = hash.map { |locale, yaml|
      data = begin
        YAML.load("---\n#{yaml}")
      rescue
      end
      [ locale, data ]
    }.to_h
  end

  def liquid_data_preview_yamls
    Current.org.languages.map { |locale|
      data = @liquid_data_previews&.dig(locale)
        || I18n.with_locale(locale) { Liquid::DataPreview.for(self) }
      [ locale, data.to_yaml(line_width: -1).gsub("---\n", "") ]
    }.to_h
  end

  def liquid_data_preview
    @liquid_data_previews&.dig(I18n.locale.to_s)
  end

  def reload(*)
    @raw_contents = nil
    super
  end

  def to_param
    title
  end

  def display_name
    I18n.t("mail_template.title.#{title}")
  end

  def tag
    title.dasherize
  end

  def description
    I18n.t("mail_template.description.#{title}", days: delay_in_days).html_safe
  end

  def with_delivery_cycles_scope?
    title.in?(TITLES_WITH_DELIVERY_CYCLES_SCOPE)
  end

  def delay?
    DELAY_DEFAULTS.key?(title) && has_attribute?(:delay_in_days)
  end

  def zero_delay?
    delay? && title.in?(ZERO_DELAY_TITLES)
  end

  def positive_delay?
    delay? && !title.in?(ZERO_DELAY_TITLES)
  end

  def delay_in_days
    value = has_attribute?(:delay_in_days) ? super : nil
    return value unless DELAY_DEFAULTS.key?(title)

    value.nil? ? DELAY_DEFAULTS[title] : value
  end

  def scope_name
    TITLE_SCOPE_MAP.fetch(title)
  end

  def scope_class
    scope_name.classify.constantize
  end

  def scope_label
    case scope_name
    when "activity_participation"
      I18n.t("activities.#{Current.org.activity_i18n_scope}.one")
    when *BILLING_SCOPES
      I18n.t("active_admin.menu.billing")
    else
      scope_class.model_name.human
    end
  end

  def admin_scope_name
    scope_name.in?(BILLING_SCOPES) ? "billing" : scope_name
  end

  def mailer_preview
    "#{scope_name}_mailer_preview".classify.constantize
  end

  def action
    title.delete_prefix("#{scope_name}_")
  end

  def email_method
    "#{action}_email"
  end

  def always_active?
    title.in?(ALWAYS_ACTIVE_TITLES)
  end

  def paused_due_to_bank_connection?
    title == "invoice_overdue_notice" &&
      self[:active] &&
      Current.org.bank_connection_payment_import_failing?
  end

  def missing_bank_connection?
    title == "invoice_overdue_notice" &&
      !Current.org.bank_connection?
  end

  def inactive?
    case title
    when "invoice_overdue_notice"
      !Current.org.bank_connection? || Current.org.bank_connection_payment_import_failing?
    when "member_shop_depot_activated"
      !Current.org.feature?(:shop)
    when "price_reduction_card_expiring"
      !Current.org.feature?(:price_reductions)
    when "basket_second_last_trial"
      Current.org.trial_baskets_count < 2
    when "sepa_mandate_confirmation"
      !Current.org.sepa_configured?
    else
      false
    end
  end

  def active=(value)
    if always_active?
      super(true)
    else
      super
    end
  end

  def active
    inactive? ? false : super
  end

  def delivery_cycle_ids=(ids)
    all_ids = DeliveryCycle.order(:id).pluck(:id)
    ids = ids.map(&:presence).compact.map(&:to_i) & all_ids
    super (ids.sort == all_ids || ids.empty?) ? nil : ids
  end

  def delivery_cycle_ids
    super || DeliveryCycle.pluck(:id)
  end

  private

  def mailer
    "#{scope_name}_mailer".classify.constantize
  end

  def normalize_content(str)
    return "" if str.blank?

    Liquid::LexxyCodec.from_editor_html(str)
  end

  def active_by_default?
    title.in?(ACTIVE_BY_DEFAULT_TITLES)
  end

  def ensure_liquid_data_previews
    return if @liquid_data_previews

    self.liquid_data_preview_yamls = liquid_data_preview_yamls
  end

  def subjects_must_be_valid
    validate_liquid(:subjects)
  end

  def contents_must_be_valid
    validate_liquid(:contents)
    validate_html(:contents)
  end

  def liquid_value_for_validation(value)
    raw = value.respond_to?(:to_editor_html) ? value.to_editor_html : value
    Liquid::HtmlNormalizer.normalize(raw)
  end

  def html_value_for_validation(attr, locale)
    return @raw_contents[locale] if attr == :contents && @raw_contents&.key?(locale)

    super
  end

  def set_defaults
    return unless title.in?(TITLES)

    self.active = active_by_default? if new_record? && !active
    if Organization.languages.any? { |l| subjects[l].nil? }
      self.subjects = default_subjects
    end
    return unless new_record?

    Organization.languages.each do |locale|
      build_default_content(locale) if public_send("rich_text_content_#{locale}").nil?
    end
  end

  def build_default_content(locale)
    public_send("build_rich_text_content_#{locale}",
      body: LiquidErb.render("mail_templates/#{title}", locale: locale))
  end

  def set_delay_in_days
    return unless has_attribute?(:delay_in_days)

    self[:delay_in_days] = DELAY_DEFAULTS[title] if self[:delay_in_days].nil?
  end

  def default_subjects
    Organization.languages.reduce({}) do |h, locale|
      h[locale] = subjects[locale] || I18n.with_locale(locale) {
        I18n.t("mail_template.default_subjects.#{title}")
      }
      h
    end
  end
end
