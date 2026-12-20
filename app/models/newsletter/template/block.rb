# frozen_string_literal: true

class Newsletter
  class Template
    class Block < ApplicationRecord
      self.table_name = "newsletter_template_blocks"

      ROLES = %w[header body footer].freeze
      BLOCK_ID_FORMAT = /\A[a-zA-Z0-9_-]+\z/

      include TranslatedAttributes
      include TranslatedRichTexts
      include Liquidable

      attr_writer :kind

      belongs_to :template,
        class_name: "Newsletter::Template",
        foreign_key: "newsletter_template_id"

      translated_attributes :title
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

      scope :ordered, -> {
        order(
          Arel.sql("CASE role WHEN 'header' THEN 0 WHEN 'body' THEN 1 WHEN 'footer' THEN 2 END"),
          :position,
          :id
        )
      }
      scope :editable, -> { where(role: "body").where.not(block_id: nil) }
      scope :public_content, -> { editable.where(public_content: true) }

      validates :role, presence: true, inclusion: { in: ROLES }
      validates :position, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
      validates :block_id, presence: true, if: -> { @kind == "content" }
      validates :block_id,
        format: { with: BLOCK_ID_FORMAT },
        allow_nil: true
      validate :block_id_must_be_unique_per_template
      validate :block_id_only_on_body_role
      validate :titles_must_not_contain_liquid_tags
      validate :contents_must_be_valid

      before_validation :normalize_static_attributes
      after_update :sync_draft_newsletter_block_ids, if: :saved_change_to_block_id?

      def reload(*)
        @raw_contents = nil
        @kind = nil
        super
      end

      def block_id=(value)
        super(value.to_s.strip.presence)
      end

      def header?
        role == "header"
      end

      def body?
        role == "body"
      end

      def footer?
        role == "footer"
      end

      def editable?
        return true if @kind == "content"
        return false if @kind == "freeform"

        body? && block_id.present?
      end

      def static?
        !editable?
      end

      def kind
        @kind.presence || (editable? ? "content" : "freeform")
      end

      def to_newsletter_block(feed_enabled: false)
        Newsletter::Block.new(
          block_id: block_id,
          template_id: newsletter_template_id,
          public_content: public_content?,
          public_feed: feed_enabled,
          contents: Current.org.languages.index_with { |locale|
            public_send("rich_text_content_#{locale}")&.to_editor_html.to_s
          },
          titles: Current.org.languages.index_with { |locale|
            title(locale).presence
          }
        )
      end

      private

      def normalize_static_attributes
        if @kind == "freeform" || !body?
          self.block_id = nil
        end
        return if editable?

        self.public_content = false
        self.titles = {}
      end

      def block_id_must_be_unique_per_template
        return if block_id.blank? || newsletter_template_id.blank?

        scope = self.class.where(newsletter_template_id: newsletter_template_id, block_id: block_id)
        excluded_ids = [ id ].compact
        if template&.association(:body_blocks)&.loaded?
          excluded_ids.concat(template.body_blocks.select(&:marked_for_destruction?).filter_map(&:id))
        end
        scope = scope.where.not(id: excluded_ids) if excluded_ids.any?
        errors.add(:block_id, :taken) if scope.exists?
      end

      def block_id_only_on_body_role
        if block_id.present? && !body?
          errors.add(:block_id, :invalid)
        end
      end

      def titles_must_not_contain_liquid_tags
        return unless titles.is_a?(Hash)

        titles.each do |locale, value|
          if value.to_s.match?(/\{%|%\}/)
            errors.add("title_#{locale}".to_sym, :invalid)
          end
        end
      end

      def sync_draft_newsletter_block_ids
        old_id, new_id = saved_change_to_block_id
        return if old_id.blank? || new_id.blank?

        Newsletter::Block
          .joins(:newsletter)
          .where(newsletters: { newsletter_template_id: newsletter_template_id, sent_at: nil }, block_id: old_id)
          .update_all(block_id: new_id)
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
    end
  end
end
