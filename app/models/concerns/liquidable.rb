# frozen_string_literal: true

require "nokogiri"

module Liquidable
  extend ActiveSupport::Concern

  module RichTextContentSetters
    Rails.application.config.i18n.available_locales.each do |locale|
      define_method("content_#{locale}=") do |str|
        if str.is_a?(String)
          normalized = Liquid::LexxyCodec.from_editor_html(str)
          (@raw_contents ||= {})[locale.to_s] = normalized
          super(normalized)
        else
          @raw_contents&.delete(locale.to_s)
          super(str)
        end
      end
    end
  end

  module RichTextContents
    extend ActiveSupport::Concern

    included do
      prepend RichTextContentSetters
      validate :contents_must_be_valid
    end

    def reload(*)
      @raw_contents = nil
      super
    end

    private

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
  end

  class_methods do
    def liquidable_rich_text_contents
      include RichTextContents
    end
  end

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
