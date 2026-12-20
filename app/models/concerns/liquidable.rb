# frozen_string_literal: true

require "nokogiri"

module Liquidable
  extend ActiveSupport::Concern

  private

  def validate_liquid(attr)
    Current.org.languages.each do |locale|
      value = validation_value_for(attr, locale)
      next if value.nil?

      Liquid::Template.parse(liquid_value_for_validation(value))
    rescue Liquid::SyntaxError => e
      errors.add("#{attr.to_s.singularize}_#{locale}".to_sym, e.message)
    end
  end

  def validate_html(attr)
    Current.org.languages.each do |locale|
      html = html_value_for_validation(attr, locale)
      next if html.blank?

      doc = Nokogiri::HTML5.fragment(html, max_errors: 10)
      doc.errors.each do |err|
        errors.add(
          "#{attr.to_s.singularize}_#{locale}".to_sym,
          "HTML error at line #{err.line}: #{err.str1.underscore.humanize}")
      end
    end
  end

  def validation_value_for(attr, locale)
    rich_text_reader = "rich_text_#{attr.to_s.singularize}_#{locale}"
    if respond_to?(rich_text_reader)
      send(rich_text_reader)
    else
      send(attr)[locale]
    end
  end

  def liquid_value_for_validation(value)
    value
  end

  def html_value_for_validation(attr, locale)
    value = validation_value_for(attr, locale)
    value.respond_to?(:to_editor_html) ? value.to_editor_html : value
  end
end
