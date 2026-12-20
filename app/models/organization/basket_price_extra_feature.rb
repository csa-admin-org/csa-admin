# frozen_string_literal: true

module Organization::BasketPriceExtraFeature
  extend ActiveSupport::Concern

  DEFAULT_EXTRAS = [ 0.0, 1.0, 2.0, 4.0 ].freeze
  DEFAULT_DETAIL_LIQUID = "{% if extra != 0 %}{{ full_year_price }}{% endif %}"
  DETAIL_YEARLY_PREFIX = "{% if full_year_price != blank %}{{ full_year_price }}, {% endif %}"
  LABEL_LIQUID_VARIABLES = %w[extra].freeze
  LABEL_DETAIL_LIQUID_VARIABLES = %w[extra full_year_price].freeze
  DYNAMIC_PRICING_LIQUID_VARIABLES = %w[
    extra
    basket_size_id
    basket_size_price
    complements_price
    deliveries_count
    delivery_cycle_id
    delivery_cycle_deliveries_count
  ].freeze
  LEGACY_LABEL_REGEX = /\A\s*\{%\s*if\s+extra\s*==\s*0\s*%\}([^\{]*?)(?:\{%\s*elsif\s+extra\s*==\s*-?\d+(?:\.\d+)?\s*%\}\s*\+\s*\{\{\s*extra\s*\}\}\/[^\s\{]+\s*)?\{%\s*else\s*%\}\s*\+\s*\{\{\s*extra\s*\|\s*ceil\s*\}\}(?:\.00|\.-)\/[^\s\{]+\s*\{%\s*endif\s*%\}\s*\z/m
  CASE_EXTRA_REGEX = /\A\s*\{%\s*case\s+extra\s*%\}(.*)\{%\s*endcase\s*%\}\s*\z/m
  CASE_WHEN_REGEX = /\{%\s*when\s+(-?\d+(?:\.\d+)?)\s*%\}(.*?)(?=\{%\s*(?:when|else)\b|\z)/m
  CASE_ELSE_REGEX = /\{%\s*else\s*%\}(.*)\z/m

  included do
    translated_attributes :basket_price_extra_title, :basket_price_extra_public_title, :basket_price_extra_text
    translated_attributes :basket_price_extra_label, :basket_price_extra_label_detail

    validate :basket_price_extra_dynamic_pricing_logic_must_be_valid
    validate :basket_price_extra_labels_must_be_valid
    validate :basket_price_extra_label_details_must_be_valid

    before_create :set_basket_price_extra_defaults

    def basket_price_extra_title
      self[:basket_price_extra_titles][I18n.locale.to_s].presence
        || self.class.human_attribute_name(:basket_price_extra)
    end

    def basket_price_extra_public_title
      self[:basket_price_extra_public_titles][I18n.locale.to_s].presence
        || basket_price_extra_title
    end
  end

  def basket_price_extras?
    self[:basket_price_extras].any?
  end

  def basket_price_extras
    self[:basket_price_extras].join(", ")
  end

  def basket_price_extras=(string)
    self[:basket_price_extras] = string.to_s.split(",").map(&:presence).compact.map(&:to_f)
  end

  def basket_price_extra_label_for(locale = I18n.locale)
    if locale.to_s.in?(languages)
      basket_price_extra_label_without_fallback(locale)
    else
      basket_price_extra_label(locale)
    end
  end

  def basket_price_extra_label_detail_for(locale = I18n.locale)
    if locale.to_s.in?(languages)
      basket_price_extra_label_detail_without_fallback(locale)
    else
      basket_price_extra_label_detail(locale)
    end
  end

  def basket_price_extra_label_overrides(locale)
    raw = self[:basket_price_extra_labels][locale.to_s].to_s.strip
    return {} if raw.blank?

    if (match = raw.match(LEGACY_LABEL_REGEX))
      base_text = match[1].strip
      default_base = I18n.with_locale(locale) { I18n.t("organization.basket_price_extra_label.base_price") }
      return {} if base_text == default_base

      return { 0.0 => base_text }
    end

    parsed_case = parse_case_extra_liquid(raw)
    return nil unless parsed_case

    when_part, else_body = parsed_case
    return nil if else_body.present?

    overrides = parse_when_branches(when_part) { |_amount, body|
      next nil if body.include?("{{") || body.include?("{%")

      body.strip
    }
    return nil if overrides.nil? || orphan_extra_overrides?(overrides)

    overrides
  end

  def basket_price_extra_label_detail_parsed(locale)
    raw = self[:basket_price_extra_label_details][locale.to_s].to_s.strip
    return { show_yearly_total: false, overrides: {} } if raw.blank?
    return { show_yearly_total: true, overrides: {} } if raw.squish == DEFAULT_DETAIL_LIQUID

    parsed_case = parse_case_extra_liquid(raw)
    return nil unless parsed_case

    when_part, else_body = parsed_case
    if else_body.blank?
      show_yearly_total = false
    elsif else_body.squish == DEFAULT_DETAIL_LIQUID
      show_yearly_total = true
    else
      return nil
    end

    overrides = parse_when_branches(when_part) { |amount, body|
      text = body.strip
      if show_yearly_total && amount != 0.0
        next nil unless text.start_with?(DETAIL_YEARLY_PREFIX)

        text = text.delete_prefix(DETAIL_YEARLY_PREFIX).strip
      end
      next nil if text.include?("{{") || text.include?("{%")

      text
    }
    return nil if overrides.nil? || orphan_extra_overrides?(overrides)

    { show_yearly_total: show_yearly_total, overrides: overrides }
  end

  def basket_price_extra_editor_state
    label_overrides = languages.index_with { |l| basket_price_extra_label_overrides(l) }
    detail_parsed = languages.index_with { |l| basket_price_extra_label_detail_parsed(l) }
    label_structured = label_overrides.transform_values { |v| !v.nil? }
    detail_structured = detail_parsed.transform_values { |v| !v.nil? }
    structured_details = detail_parsed.values.compact
    show_yearly_total =
      structured_details.empty? || structured_details.any? { |p| p[:show_yearly_total] }
    custom_liquid =
      basket_price_extra_dynamic_pricing.present? ||
        label_structured.values.any?(false) ||
        detail_structured.values.any?(false)
    liquid_errors =
      errors.attribute_names.any? { |attr|
        attr == :basket_price_extra_dynamic_pricing ||
          attr.to_s.start_with?("basket_price_extra_label_", "basket_price_extra_label_detail_")
      }

    {
      label_overrides: label_overrides,
      detail_parsed: detail_parsed,
      label_structured: label_structured,
      detail_structured: detail_structured,
      show_yearly_total: show_yearly_total,
      custom_liquid: custom_liquid,
      advanced_open: custom_liquid || liquid_errors
    }
  end

  def calculate_basket_price_extra(
    extra,
    basket_size_price,
    basket_size_id,
    complements_price,
    deliveries_count,
    delivery_cycle: nil,
    basket_size: nil)
    return extra unless basket_price_extra_dynamic_pricing?

    template = Liquid::Template.parse(basket_price_extra_dynamic_pricing)
    template.render(
      basket_price_extra_dynamic_pricing_context(
        extra: extra,
        basket_size_price: basket_size_price,
        basket_size_id: basket_size_id,
        complements_price: complements_price,
        deliveries_count: deliveries_count,
        delivery_cycle: delivery_cycle,
        basket_size: basket_size)
    ).to_f
  end

  def basket_price_extra_dynamic_pricing_context(
    extra:,
    basket_size_price:,
    basket_size_id:,
    complements_price:,
    deliveries_count:,
    delivery_cycle: nil,
    basket_size: nil,
    delivery_cycle_deliveries_count: nil)
    cycle_count =
      if delivery_cycle_deliveries_count.nil?
        delivery_cycle_deliveries_count(delivery_cycle, basket_size)
      else
        delivery_cycle_deliveries_count.to_f
      end
    {
      "extra" => extra.to_f,
      "basket_size_price" => basket_size_price.to_f,
      "basket_size_id" => basket_size_id,
      "complements_price" => complements_price.to_f,
      "deliveries_count" => deliveries_count.to_f,
      "delivery_cycle_id" => delivery_cycle&.id,
      "delivery_cycle_deliveries_count" => cycle_count
    }
  end

  def default_basket_price_extra_label_details
    Organization.languages.index_with do |_locale|
      DEFAULT_DETAIL_LIQUID
    end
  end

  private

  def parse_case_extra_liquid(raw)
    match = raw.match(CASE_EXTRA_REGEX)
    return nil unless match

    inner = match[1]
    if (else_match = inner.match(CASE_ELSE_REGEX))
      [ inner[0...else_match.begin(0)], else_match[1].strip ]
    else
      [ inner, "" ]
    end
  end

  def parse_when_branches(when_part)
    trimmed = when_part.strip
    return {} if trimmed.blank?
    return nil unless trimmed.start_with?("{%")

    overrides = {}
    cursor = 0
    when_part.scan(CASE_WHEN_REGEX) do |num, body|
      match_data = Regexp.last_match
      return nil if when_part[cursor...match_data.begin(0)].strip.present?

      amount = num.to_f
      return nil if overrides.key?(amount)

      parsed_body = yield(amount, body)
      return nil if parsed_body.blank?

      overrides[amount] = parsed_body
      cursor = match_data.end(0)
    end
    return nil if cursor.zero? || when_part[cursor..].strip.present?

    overrides
  end

  def orphan_extra_overrides?(overrides)
    configured = self[:basket_price_extras].map(&:to_f)
    overrides.keys.any? { |k| !configured.include?(k) }
  end

  def delivery_cycle_deliveries_count(delivery_cycle, basket_size)
    return 0.0 unless delivery_cycle

    count =
      if basket_size
        delivery_cycle.billable_deliveries_count_for_basket_size(basket_size)
      else
        delivery_cycle.billable_deliveries_count
      end
    count.to_f
  end

  def set_basket_price_extra_defaults
    self.basket_price_extra_labels = {}
    self.basket_price_extra_label_details = default_basket_price_extra_label_details
  end

  def basket_price_extra_dynamic_pricing_logic_must_be_valid
    Liquid::Template.parse(basket_price_extra_dynamic_pricing)
  rescue Liquid::SyntaxError => e
    errors.add(:basket_price_extra_dynamic_pricing, e.message)
  end

  def basket_price_extra_labels_must_be_valid
    validate_translated_liquid(:basket_price_extra_labels)
  end

  def basket_price_extra_label_details_must_be_valid
    validate_translated_liquid(:basket_price_extra_label_details)
  end

  def validate_translated_liquid(attr)
    languages.each do |locale|
      Liquid::Template.parse(self[attr][locale])
    rescue Liquid::SyntaxError => e
      errors.add(:"#{attr.to_s.singularize}_#{locale}", e.message)
    end
  end
end
