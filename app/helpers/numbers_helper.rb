# frozen_string_literal: true

module NumbersHelper
  include ActiveSupport::NumberHelper

  NBSP = "\u00A0"
  EUR_SUFFIX_LOCALES = %w[de fr it].freeze

  def currency_symbol(currency_code = nil)
    currency_code ||= Current.org.currency_code
    case currency_code
    when "EUR"; "€"
    else
      currency_code
    end
  end

  def currency_unit_suffix?(currency_code = nil, locale: I18n.locale)
    code = (currency_code || Current.org.currency_code).to_s
    code == "EUR" && EUR_SUFFIX_LOCALES.include?(locale.to_s)
  end

  def currency_format(currency_code = nil, locale: I18n.locale, prefix: false)
    if !prefix && currency_unit_suffix?(currency_code, locale: locale)
      "%n#{NBSP}%u"
    else
      "%u#{NBSP}%n"
    end
  end

  def currency_negative_format(currency_code = nil, locale: I18n.locale, prefix: false)
    code = (currency_code || Current.org.currency_code).to_s
    if !prefix && currency_unit_suffix?(code, locale: locale)
      "-%n#{NBSP}%u"
    elsif code == "EUR" && locale.to_s == "en"
      "-%u#{NBSP}%n"
    else
      "%u#{NBSP}-%n"
    end
  end

  def ccur(object, attr, **options)
    cur(object.public_send(attr), currency_code: object.currency_code, **options)
  end

  def cur(amount, unit: true, currency_code: nil, **options)
    amount ||= 0
    code = currency_code || Current.org.currency_code
    options[:unit] = unit ? currency_symbol(code) : ""
    options[:format] ||=
      if unit
        currency_format(code, prefix: unit == :prefix)
      else
        "%n"
      end
    options[:negative_format] ||=
      if unit
        currency_negative_format(code, prefix: unit == :prefix)
      else
        "-%n"
      end
    number_to_currency(amount, **options)
  end

  def cur_range(min, max, unit: true, currency_code: nil, **options)
    min_str = min.is_a?(String) ? min : cur(min, unit: false, **options)
    max_str = max.is_a?(String) ? max : cur(max, unit: false, **options)
    range = "#{min_str}-#{max_str}"
    return range unless unit

    code = currency_code || Current.org.currency_code
    format = options[:format] || currency_format(code, prefix: unit == :prefix)
    format.sub("%u", currency_symbol(code)).sub("%n", range)
  end

  def kg(amount)
    number = number_to_rounded(amount,
      precision: 2,
      strip_insignificant_zeros: true)
    "#{sprintf("%.1f", number)}#{NBSP}kg"
  end

  # Shop quantities and piece weights. Up to 3 decimals, zeros stripped.
  # Round first so a SQLite SUM float does not print as 1.2500000000000002.
  def shop_quantity(number)
    return if number.nil?

    rounded = number.to_d.round(3)
    text = rounded.to_s("F")
    text.sub(/\.0+\z/, "").sub(/(\.[0-9]*?)0+\z/, "\\1")
  end

  def shop_weight(amount)
    I18n.t("units.kg_quantity", quantity: shop_quantity(amount))
  end

  def shop_unit_price(amount, variant)
    "#{cur(amount)}/#{I18n.t("units.#{variant.unit}.short")}"
  end

  def shop_catalog_price(variant)
    content_tag(:span, class: "shop-catalog-price") do
      safe_join([
        content_tag(:span, cur(variant.price), class: "shop-catalog-price-amount"),
        content_tag(:span, "/#{I18n.t("units.#{variant.unit}.short")}", class: "shop-catalog-price-unit")
      ])
    end
  end

  def shop_quantity_with_unit(quantity, variant)
    variant.kg? ? shop_weight(quantity) : shop_quantity(quantity)
  end

  def _number_to_percentage(number, **options)
    txt = number_to_percentage(number, **options)
    if number.positive?
      "+#{txt}"
    else
      txt
    end
  end

  def prefer_integer(number)
    return unless number
    return if number&.zero?

    number == number.to_i ? number.to_i : number
  end

  def basket_price_extra_default_label(extra, org: Current.org)
    extra = extra.to_f
    if extra.zero?
      I18n.t("organization.basket_price_extra_label.base_price")
    else
      sign = extra.positive? ? "+" : "-"
      amount = cur(extra.abs, currency_code: org.currency_code).strip
      basket = I18n.t("organization.basket_price_extra_label.basket")
      "#{sign} #{amount}/#{basket}"
    end
  end
end
