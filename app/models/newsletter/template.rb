# frozen_string_literal: true

class Newsletter
  class Template < ApplicationRecord
    self.table_name = "newsletter_templates"

    DEFAULTS = %w[simple next_delivery].freeze

    include TranslatedAttributes
    include Auditable

    attr_accessor :no_preview

    has_many :newsletters, foreign_key: "newsletter_template_id"
    has_many :publications,
      class_name: "Newsletter::Publication",
      foreign_key: "newsletter_template_id",
      dependent: :restrict_with_exception
    has_many :template_blocks,
      -> { ordered },
      class_name: "Newsletter::Template::Block",
      foreign_key: "newsletter_template_id",
      inverse_of: :template,
      dependent: :destroy
    has_one :header_block,
      -> { where(role: "header") },
      class_name: "Newsletter::Template::Block",
      foreign_key: "newsletter_template_id",
      inverse_of: :template,
      dependent: :destroy
    has_many :body_blocks,
      -> { where(role: "body").order(:position, :id) },
      class_name: "Newsletter::Template::Block",
      foreign_key: "newsletter_template_id",
      inverse_of: :template,
      dependent: :destroy
    has_one :footer_block,
      -> { where(role: "footer") },
      class_name: "Newsletter::Template::Block",
      foreign_key: "newsletter_template_id",
      inverse_of: :template,
      dependent: :destroy

    accepts_nested_attributes_for :header_block, :footer_block,
      allow_destroy: true,
      reject_if: :blank_edge_block?
    accepts_nested_attributes_for :body_blocks, allow_destroy: true

    audited_attributes :titles, :feed_enabled

    translated_attributes :title, required: true

    validate :body_block_ids_must_be_unique
    validate :at_least_one_block_must_be_present
    validate :feed_enabled_requires_public_content_block

    before_save :destroy_marked_body_blocks

    def self.create_defaults!
      DEFAULTS.each do |key|
        titles = Organization.languages.index_with { |l|
          I18n.with_locale(l) { I18n.t("newsletters.template.#{key}.title") }
        }
        legacy_contents = Organization.languages.index_with { |l|
          LiquidErb.render("newsletter_templates/#{key}", locale: l)
        }
        create_from_legacy_contents!(titles: titles, contents: legacy_contents)
      end
    end

    def self.create_from_legacy_contents!(titles:, contents:, feed_enabled: false)
      specs, = Liquid::TemplateConverter.split_newsletter_blocks(contents)
      template = new(titles: titles, feed_enabled: feed_enabled)
      specs.each do |spec|
        attrs = {
          role: spec[:role],
          position: spec[:position],
          block_id: spec[:block_id],
          titles: spec[:titles],
          public_content: spec[:public_content]
        }
        spec[:contents].each do |locale, body_html|
          attrs["content_#{locale}"] = body_html if body_html.present?
        end
        case spec[:role]
        when "header" then template.build_header_block(attrs)
        when "footer" then template.build_footer_block(attrs)
        else template.body_blocks.build(attrs)
        end
      end
      template.save!
      template
    end

    def self.members_feed_host
      Tenant.local_url_options(Tenant.members_host)[:host]
    end

    def ordered_blocks
      list = []
      list << header_block if header_block && !header_block.marked_for_destruction?
      sorted_body = body_blocks
        .reject(&:marked_for_destruction?)
        .sort_by.with_index { |b, idx| [ b.position.to_i, idx ] }
      list.concat(sorted_body)
      list << footer_block if footer_block && !footer_block.marked_for_destruction?
      list
    end

    def editable_blocks
      body_blocks
        .reject(&:marked_for_destruction?)
        .select(&:editable?)
        .sort_by.with_index { |b, idx| [ b.position.to_i, idx ] }
    end

    def content_block_ids
      editable_blocks.map(&:block_id)
    end

    def public_content_blocks
      editable_blocks.select(&:public_content?)
    end

    def public_content_block_ids
      public_content_blocks.map(&:block_id)
    end

    def blocks
      editable_blocks.map { |b| b.to_newsletter_block(feed_enabled: feed_enabled?) }
    end

    def duplicate_blocks_from(source)
      if source.header_block
        build_header_block(copy_block_attributes(source.header_block))
      end
      source.body_blocks.each_with_index do |block, idx|
        body_blocks.build(copy_block_attributes(block).merge(position: idx))
      end
      if source.footer_block
        build_footer_block(copy_block_attributes(source.footer_block))
      end
    end

    def snapshot_contents(view_context: NewsletterMailer.new.view_context)
      Current.org.languages.index_with do |locale|
        I18n.with_locale(locale) do
          ordered_blocks.filter_map { |block|
            if block.editable?
              parts = [ %(id: "#{block.block_id}") ]
              title = block.title(locale).to_s.strip
              if title.present?
                safe_title = title.gsub('"', "&quot;").gsub("%}", "% }")
                parts << %(title: "#{safe_title}")
              end
              parts << "public: true" if block.public_content?
              default_html = render_block_html(block, locale, view_context: view_context)
              if default_html.present?
                "{% content #{parts.join(", ")} %}\n#{default_html}\n{% endcontent %}"
              else
                "{% content #{parts.join(", ")} %}{% endcontent %}"
              end
            else
              render_block_html(block, locale, view_context: view_context).presence
            end
          }.join("\n\n")
        end
      end
    end

    def mail_preview(locale)
      mailer_preview.call(email_method,
        template: self,
        blocks: blocks,
        locale: locale,
        template_preview: true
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
          || I18n.with_locale(locale) {
            Liquid::DataPreview.for(self).merge(
              "subject" => I18n.t("newsletters.template.subject"))
          }
        [ locale, data.to_yaml(line_width: -1).gsub("---\n", "") ]
      }.to_h
    end

    def liquid_data_preview
      return if no_preview

      unless @liquid_data_previews
        self.liquid_data_preview_yamls = liquid_data_preview_yamls
      end
      @liquid_data_previews&.dig(I18n.locale.to_s)
    end

    def feed_url
      return unless feed_enabled?

      Rails.application.routes.url_helpers.members_newsletter_feed_url(
        **Tenant.local_url_options(Tenant.members_host),
        template_id: id)
    end

    def mailer_preview; NewsletterMailerPreview end
    def email_method; :newsletter_email end
    def tag; nil end

    def can_update?; true end
    def can_destroy?
      newsletters.none?
    end

    private

    def destroy_marked_body_blocks
      body_blocks.select { |b| b.persisted? && b.marked_for_destruction? }.each(&:destroy!)
    end

    def blank_edge_block?(attrs)
      attrs["id"].blank? &&
        attrs.except("id", "role", "position", "_destroy", "kind").values.all?(&:blank?)
    end

    def copy_block_attributes(block)
      attrs = {
        role: block.role,
        position: block.position,
        block_id: block.block_id,
        titles: block.titles.dup,
        public_content: block.public_content
      }
      Organization.languages.each do |locale|
        html = block.public_send("content_#{locale}").to_editor_html
        attrs["content_#{locale}"] = html if html.present?
      end
      attrs
    end

    def render_block_html(block, locale, view_context:)
      rich_text = block.public_send("content_#{locale}")
      return "" unless rich_text&.body

      rendered = view_context.render_action_text_content(rich_text.body)
      unwrapped = ActionTextHtml.unwrap_attachments(rendered)
      Liquid::HtmlNormalizer.normalize(%(<div class="rich-text">#{unwrapped}</div>))
    end

    def body_block_ids_must_be_unique
      seen = Set.new
      body_blocks.reject(&:marked_for_destruction?).each do |block|
        next unless block.editable? && block.block_id.present?

        if seen.include?(block.block_id)
          block.errors.add(:block_id, :taken)
          errors.add(:base, :content_block_ids_must_be_unique) unless errors.added?(:base, :content_block_ids_must_be_unique)
        else
          seen.add(block.block_id)
        end
      end
    end

    def at_least_one_block_must_be_present
      has_any = ordered_blocks.any? { |b| b.editable? || b.any_contents? }
      errors.add(:base, :blank) unless has_any
    end

    def feed_enabled_requires_public_content_block
      return unless feed_enabled?

      if public_content_block_ids.empty?
        errors.add(:feed_enabled, :requires_public_content_block)
      end
    end
  end
end
