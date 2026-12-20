# frozen_string_literal: true

class Newsletter
  class Block < ApplicationRecord
    include TranslatedRichTexts
    include Liquidable

    attr_accessor :titles, :template_id, :public_content, :public_feed

    self.table_name = "newsletter_blocks"

    belongs_to :newsletter

    translated_rich_texts :content

    prepend(Module.new do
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
    end)

    validate :contents_must_be_valid

    def reload(*)
      @raw_contents = nil
      super
    end

    def data_name
      "#{block_id}_content"
    end

    def public_content?
      !!public_content
    end

    def public_feed?
      !!public_feed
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
end
