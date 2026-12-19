# frozen_string_literal: true

module Organization::ActivityFeature
  extend ActiveSupport::Concern

  ACTIVITY_I18N_SCOPES = %w[
    hour_work
    halfday_work
    day_work
    basket_preparation
  ]
  ACTIVITY_PARTICIPATIONS_DEMANDED_LOGIC_PRESETS = {
    "pro_rata_cycle" => <<~LIQUID,
      {% if member.salary_basket %}
        0
      {% else %}
        {{ membership.baskets | divided_by: membership.full_year_deliveries | times: membership.full_year_activity_participations | round }}
      {% endif %}
    LIQUID
    "pro_rata_max_deliveries" => <<~LIQUID,
      {% if member.salary_basket %}
        0
      {% else %}
        {{ membership.baskets | divided_by: full_year_max_deliveries | times: membership.full_year_activity_participations | round }}
      {% endif %}
    LIQUID
    "full_year" => <<~LIQUID
      {% if member.salary_basket %}
        0
      {% else %}
        {{ membership.full_year_activity_participations }}
      {% endif %}
    LIQUID
  }.freeze
  ACTIVITY_PARTICIPATIONS_DEMANDED_LOGIC_DEFAULT = ACTIVITY_PARTICIPATIONS_DEMANDED_LOGIC_PRESETS["pro_rata_cycle"]

  included do
    attribute :activity_participations_demanded_logic, :string, default: -> {
      ACTIVITY_PARTICIPATIONS_DEMANDED_LOGIC_DEFAULT
    }

    translated_attributes :activity_participations_form_detail

    validates :activity_i18n_scope, inclusion: { in: -> { ACTIVITY_I18N_SCOPES } }
    validates :activity_participation_deletion_deadline_in_days,
      numericality: { greater_than_or_equal_to: 1, allow_nil: true }
    validates :activity_availability_limit_in_days,
      numericality: { greater_than_or_equal_to: 0 }
    validates :activity_price,
      numericality: { greater_than_or_equal_to: 0 }
    validates :activity_participations_form_min, :activity_participations_form_max,
      numericality: { greater_than_or_equal_to: 0, allow_nil: true }
    validates :activity_participations_form_step,
      numericality: { greater_than_or_equal_to: 1 }, presence: true
    validate :activity_participations_demanded_logic_must_be_valid
  end

  class_methods do
    def activity_i18n_scopes = ACTIVITY_I18N_SCOPES
    def activity_participations_demanded_logic_default = ACTIVITY_PARTICIPATIONS_DEMANDED_LOGIC_DEFAULT
    def activity_participations_demanded_logic_presets = ACTIVITY_PARTICIPATIONS_DEMANDED_LOGIC_PRESETS
  end

  def activity_participations_demanded_logic_preset
    return "custom" if errors[:activity_participations_demanded_logic].any?

    normalized = activity_participations_demanded_logic.to_s.squish
    ACTIVITY_PARTICIPATIONS_DEMANDED_LOGIC_PRESETS.each do |key, template|
      return key if template.squish == normalized
    end
    "custom"
  end

  def activity_participations_form?
    activity_participations_form_min || activity_participations_form_max
  end

  def activity_phone=(phone)
    super PhonyRails.normalize_number(phone, default_country_code: country_code)
  end

  def activity_phone
    super.presence&.phony_formatted(format: :international)
  end

  private

  def activity_participations_demanded_logic_must_be_valid
    Liquid::Template.parse(activity_participations_demanded_logic)
  rescue Liquid::SyntaxError => e
    errors.add(:activity_participations_demanded_logic, e.message)
  end
end
