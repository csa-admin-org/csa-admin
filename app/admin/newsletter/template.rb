# frozen_string_literal: true

ActiveAdmin.register Newsletter::Template do
  menu false
  actions :all, except: [ :show ]

  breadcrumb do
    links = [ link_to(Newsletter.model_name.human(count: 2), newsletters_path) ]
    if params[:action] != "index"
      links << link_to(Newsletter::Template.model_name.human(count: 2), newsletter_templates_path)
    end
    links
  end

  includes :newsletters
  index download_links: false do
    column :title, sortable: true
    column :newsletters, ->(t) {
      link_to t.newsletters.count, newsletters_path(q: { template_id_eq: t.id })
    }, class: "text-right"
    column :feed_enabled, ->(t) {
      aligned_status_tag(t.feed_enabled?)
    }, class: "text-right"
    actions do |template|
      link_to(new_newsletter_template_path(template_id: template.id), title: t(".duplicate")) do
        icon "copy", class: "icon-5"
      end
    end
  end

  sidebar :info, only: :index do
    side_panel t(".info"), action: handbook_icon_link("newsletters", anchor: "templates") do
      para t(".newsletter_template_info")
    end
  end

  form data: {
    controller: "code-editor template-sections",
    code_editor_target: "form",
    code_editor_preview_path_value: "/newsletter_templates/preview"
  } do |f|
    newsletter_template = f.object
    template_catalog = Liquid::VariableCatalog.for_newsletter_template

    f.inputs t(".details"), icon: "notebook-text",
      action: handbook_icon_link("newsletters", anchor: "templates") do
      translated_input(f, :titles)

      f.input :feed_enabled, as: :boolean,
        hint: t("formtastic.hints.newsletter/template.feed_enabled_html"),
        input_html: {
          data: {
            template_sections_target: "feedEnabled",
            action: "change->template-sections#syncFeedVisibility change->code-editor#updatePreview"
          }
        }

      if newsletter_template.persisted? && newsletter_template.feed_url
        li class: "input" do
          label t("active_admin.resources.newsletter_template.feed_url"), class: "label"
          div class: "inline-hints newsletter-feed-url" do
            a newsletter_template.feed_url, href: newsletter_template.feed_url, target: "_blank", rel: "noopener"
          end
        end
      end
    end

    f.semantic_errors :base

    header = newsletter_template.header_block || newsletter_template.build_header_block(role: "header")
    f.inputs t("active_admin.resources.newsletter_template.header"), icon: "notepad-text" do
      f.semantic_fields_for :header_block, header do |hf|
        hf.input :id, as: :hidden if header.persisted?
        translated_input(hf, :contents,
          as: :action_text,
          required: false,
          hint: t("formtastic.hints.liquid_html"),
          input_html: liquid_lexxy_input_html(
            preset: "newsletter_template",
            catalog: template_catalog,
            surface: "newsletter_template",
            blocks: true,
            data: { action: "lexxy:change->code-editor#updatePreview" }
          ).merge(
            value: ->(locale) { Liquid::LexxyCodec.to_editor_html(header.contents[locale]) }
          ))
      end
    end

    render_block = ->(ctx, block, child_index) {
      kind = block.kind
      is_content = kind == "content"
      ctx.fieldset class: "inputs has-many-fields template-section template-section--#{kind}",
        "data-template-sections-target" => "row" do
        ctx.ol do
          ctx.li class: "template-section__header" do
            ctx.span t("active_admin.resources.newsletter_template.section_kind_#{kind}"),
              class: "template-section__badge template-section__badge--#{kind}"
            ctx.div class: "template-section__controls" do
              ctx.button "↑",
                type: "button",
                class: "template-section__move",
                title: t("active_admin.resources.newsletter_template.move_up"),
                "aria-label" => t("active_admin.resources.newsletter_template.move_up"),
                "data-action" => "click->template-sections#moveUp"
              ctx.button "↓",
                type: "button",
                class: "template-section__move",
                title: t("active_admin.resources.newsletter_template.move_down"),
                "aria-label" => t("active_admin.resources.newsletter_template.move_down"),
                "data-action" => "click->template-sections#moveDown"
              ctx.button type: "button",
                class: "template-section__remove",
                title: t("active_admin.has_many_remove"),
                "aria-label" => t("active_admin.has_many_remove"),
                "data-action" => "click->template-sections#remove" do
                ctx.text_node icon("trash", class: "icon-4")
              end
            end
          end

          ctx.text_node(f.form_builder.semantic_fields_for(:body_blocks, block, child_index: child_index) { |ff|
            ff.input(:id, as: :hidden) if block.persisted?
            ff.input(:_destroy, as: :hidden, input_html: { value: "0", class: "template-section__destroy" })
            ff.input(:kind, as: :hidden, input_html: { value: kind })
            ff.input(:position, as: :hidden, input_html: { value: block.position })

            if is_content
              ff.input(:block_id,
                required: true,
                placeholder: "intro",
                hint: t("active_admin.resources.newsletter_template.block_id_hint"),
                input_html: {
                  class: "template-section__block-id",
                  autocomplete: "off",
                  spellcheck: false,
                  data: { action: "input->code-editor#updatePreview" }
                })

              Current.org.languages.each do |locale|
                ff.input(:"title_#{locale}",
                  label: label_with_language(Newsletter::Template::Block.human_attribute_name(:title), locale),
                  required: false,
                  hint: (t("active_admin.resources.newsletter_template.title_hint") if locale == Current.org.languages.last),
                  input_html: {
                    value: block.titles[locale],
                    data: { action: "input->code-editor#updatePreview" }
                  })
              end

              ff.input(:public_content,
                as: :boolean,
                wrapper_html: {
                  class: "template-section__public-field",
                  hidden: !newsletter_template.feed_enabled?,
                  data: { template_sections_target: "publicField" }
                },
                input_html: {
                  data: { action: "change->code-editor#updatePreview" }
                })

              has_content_errors = Current.org.languages.any? { |l| block.errors[:"content_#{l}"].any? }
              open_attr = (block.any_contents? || has_content_errors) ? " open" : ""
              summary_text = ERB::Util.html_escape(t("active_admin.resources.newsletter_template.default_content"))
              ff.template.concat(%(<li class="template-section__default-content"><details#{open_attr}><summary>#{summary_text}</summary><ol>).html_safe)
              Current.org.languages.each do |locale|
                ff.input(:"content_#{locale}",
                  as: :action_text,
                  label: label_with_language(Newsletter::Template::Block.human_attribute_name(:content), locale),
                  required: false,
                  hint: t("formtastic.hints.liquid_html"),
                  input_html: liquid_lexxy_input_html(
                    preset: "newsletter_template",
                    catalog: template_catalog,
                    surface: "newsletter_template",
                    blocks: true,
                    data: { action: "lexxy:change->code-editor#updatePreview" }
                  ).merge(
                    value: Liquid::LexxyCodec.to_editor_html(block.contents[locale])
                  ))
              end
              ff.template.concat("</ol></details></li>".html_safe)
            else
              desc_text = ERB::Util.html_escape(t("active_admin.resources.newsletter_template.freeform_description"))
              ff.template.concat(%(<li class="template-section__description">#{desc_text}</li>).html_safe)
              Current.org.languages.each do |locale|
                ff.input(:"content_#{locale}",
                  as: :action_text,
                  label: label_with_language(Newsletter::Template::Block.human_attribute_name(:content), locale),
                  required: false,
                  hint: t("formtastic.hints.liquid_html"),
                  input_html: liquid_lexxy_input_html(
                    preset: "newsletter_template",
                    catalog: template_catalog,
                    surface: "newsletter_template",
                    blocks: true,
                    data: { action: "lexxy:change->code-editor#updatePreview" }
                  ).merge(
                    value: Liquid::LexxyCodec.to_editor_html(block.contents[locale])
                  ))
              end
            end
          })
        end
      end
    }

    f.inputs t("active_admin.resources.newsletter_template.sections"), icon: "list-tree" do
      li class: "has-many-container template-sections-container" do
        div class: "template-sections-list", "data-template-sections-target" => "list" do
          visible_body_blocks = newsletter_template.body_blocks
            .reject(&:marked_for_destruction?)
            .sort_by.with_index { |b, idx| [ b.position.to_i, idx ] }
          visible_body_blocks.each_with_index do |block, idx|
            render_block.call(self, block, idx)
          end
        end

        destroyed_body_blocks = newsletter_template.body_blocks.select { |b| b.persisted? && b.marked_for_destruction? }
        destroyed_body_blocks.each_with_index do |block, idx|
          text_node(f.form_builder.semantic_fields_for(:body_blocks, block, child_index: "destroyed_#{idx}") { |ff|
            ff.input(:id, as: :hidden)
            ff.input(:_destroy, as: :hidden, input_html: { value: "1" })
          })
        end

        content_template_html = Arbre::Context.new({}, helpers) {
          render_block.call(
            self,
            Newsletter::Template::Block.new(role: "body", kind: "content"),
            "NEW_SECTION_RECORD")
        }.to_s.to_str
        freeform_template_html = Arbre::Context.new({}, helpers) {
          render_block.call(
            self,
            Newsletter::Template::Block.new(role: "body", kind: "freeform"),
            "NEW_SECTION_RECORD")
        }.to_s.to_str

        div class: "template-sections-actions" do
          button type: "button",
            class: "template-sections-add",
            "data-action" => "click->template-sections#add",
            "data-template-html" => content_template_html do
            text_node "#{icon("plus", class: "icon-4")} #{t("active_admin.resources.newsletter_template.add_content_section")}".html_safe
          end
          button type: "button",
            class: "template-sections-add",
            "data-action" => "click->template-sections#add",
            "data-template-html" => freeform_template_html do
            text_node "#{icon("plus", class: "icon-4")} #{t("active_admin.resources.newsletter_template.add_freeform_section")}".html_safe
          end
        end
      end
    end

    footer = newsletter_template.footer_block || newsletter_template.build_footer_block(role: "footer")
    f.inputs t("active_admin.resources.newsletter_template.footer"), icon: "notepad-text" do
      f.semantic_fields_for :footer_block, footer do |ff|
        ff.input :id, as: :hidden if footer.persisted?
        translated_input(ff, :contents,
          as: :action_text,
          required: false,
          hint: t("formtastic.hints.liquid_html"),
          input_html: liquid_lexxy_input_html(
            preset: "newsletter_template",
            catalog: template_catalog,
            surface: "newsletter_template",
            blocks: true,
            data: { action: "lexxy:change->code-editor#updatePreview" }
          ).merge(
            value: ->(locale) { Liquid::LexxyCodec.to_editor_html(footer.contents[locale]) }
          ))
      end
    end

    mail_preview_inputs(self, f, newsletter_template)
    f.actions
  end

  edge_block_params = [
    :id,
    :_destroy,
    *I18n.available_locales.map { |l| "content_#{l}" }
  ]

  body_block_params = [
    :id,
    :_destroy,
    :kind,
    :position,
    :block_id,
    :public_content,
    *I18n.available_locales.map { |l| "title_#{l}" },
    *I18n.available_locales.map { |l| "content_#{l}" }
  ]

  permit_params(
    :feed_enabled,
    *I18n.available_locales.map { |l| "title_#{l}" },
    header_block_attributes: edge_block_params,
    footer_block_attributes: edge_block_params,
    body_blocks_attributes: body_block_params,
    liquid_data_preview_yamls: I18n.available_locales)

  collection_action :preview, method: :post do
    authorize! :preview, Newsletter::Template
    @newsletter_template = resource_class.new
    attrs = permitted_params[:newsletter_template].to_h
    %w[header_block_attributes footer_block_attributes].each do |key|
      attrs[key]&.delete("id")
    end
    if attrs["body_blocks_attributes"].is_a?(Hash)
      attrs["body_blocks_attributes"] = attrs["body_blocks_attributes"].each_with_object({}) do |(idx, block_attrs), h|
        next if ActiveModel::Type::Boolean.new.cast(block_attrs["_destroy"])

        h[idx] = block_attrs.except("id", "_destroy")
      end
    end
    resource.assign_attributes(attrs)
    render json: {
      previews: Current.org.languages.index_with { |locale|
        view_context.mail_preview_srcdoc(resource.mail_preview(locale))
      }
    }
  end

  before_build do |resource|
    if template = Newsletter::Template.find_by(id: params[:template_id])
      resource.titles = template.titles.transform_keys(&:to_sym).map { |locale, title|
        copy_word = I18n.t("newsletters.template.copy", locale: locale)
        [ locale, "#{title} (#{copy_word})" ]
      }.to_h
      resource.duplicate_blocks_from(template)
      resource.feed_enabled = template.feed_enabled
    elsif params[:action] == "new" && resource.body_blocks.empty?
      resource.body_blocks.build(role: "body", position: 0, block_id: "text")
    end
  end

  order_by(:title) do |clause|
    config
      .resource_class
      .order_by_title(clause.order)
      .order_values
      .join(" ")
  end

  config.filters = false
  config.sort_order = "title_asc"
end
