# frozen_string_literal: true

module FormsHelper
  def autofill_sinks
    tag.div(class: "autofill-sink", aria: { hidden: true }) {
      safe_join(
        [
          [ "name", "name", "text", "Name" ],
          [ "email", "email", "email", "Email" ],
          [ "tel", "tel", "tel", "Phone" ],
          [ "organization", "organization", "text", "Organization" ]
        ].map { |name, token, type, label|
          tag.label {
            tag.span(label) +
              tag.input(
                type: type,
                name: name,
                autocomplete: token,
                tabindex: -1,
                form: "")
          }
        })
    }
  end

  def liquid_lexxy_prompts(surface:, title: nil, public_only: false, blocks: false)
    base_params = { surface: surface }
    base_params[:title] = title if title.present?
    base_params[:public] = "true" if public_only

    output_params = base_params.merge(context: "output")
    output_params[:blocks] = "true" if blocks
    tag_params = base_params.merge(context: "tag")

    safe_join([
      content_tag("lexxy-prompt", "",
        trigger: "/",
        "insert-editable-text": "",
        "only-at": '^(?:(?!\{%[^%]*$)[\s\S])*(?:^|[ \n])\(?',
        src: liquid_prompts_path(output_params)),
      content_tag("lexxy-prompt", "",
        trigger: "/",
        "insert-editable-text": "",
        "only-at": '\{%[^%]*[ (]',
        src: liquid_prompts_path(tag_params))
    ])
  end

  def liquid_lexxy_input_html(preset:, catalog:, surface:, title: nil, public_only: false, blocks: false, data: {})
    {
      preset: preset,
      prompts: liquid_lexxy_prompts(
        surface: surface,
        title: title,
        public_only: public_only,
        blocks: blocks),
      data: {
        liquid_config: catalog.to_editor_config.to_json
      }.merge(data)
    }
  end

  def newsletter_block_content_hint(block)
    if block.public_content? && block.public_feed?
      content_tag(:span, class: "newsletter-public-hint") do
        safe_join([
          content_tag(:span,
            t("formtastic.hints.newsletter/block.public_content_html").html_safe),
          tooltip(
            "newsletter-block-#{block.template_id}-#{block.block_id}-public",
            t("active_admin.resource.form.newsletter.public_content_tooltip"),
            trigger_class: "cluster is-snug is-nowrap is-soft") do
            safe_join([
              icon("eye", class: "icon-4"),
              content_tag(:span,
                t("active_admin.resource.form.newsletter.public_content"),
                class: "font-medium")
            ])
          end
        ])
      end
    else
      t("formtastic.hints.liquid_html").html_safe
    end
  end

  def mail_preview_inputs(arbre, form, record)
    param_key = record.class.model_name.param_key
    arbre.div "data-controller" => "iframe", class: "mail-preview-grid" do
      Current.org.languages.each do |locale|
        arbre.div class: "mail-preview-pane" do
          title = I18n.t("active_admin.resource.form.preview")
          title += " (#{I18n.t("languages.#{locale}")})" if Current.org.languages.many?
          form.inputs title, icon: "eye" do
            arbre.li class: "iframe-wrapper" do
              arbre.iframe(
                srcdoc: mail_preview_srcdoc(record.mail_preview(locale)),
                sandbox: mail_preview_iframe_sandbox,
                scrolling: "no",
                class: "mail_preview",
                id: "mail_preview_#{locale}",
                "data-iframe-target" => "iframe")
            end
            arbre.li class: "input liquid-advanced-item mail-preview-data-item" do
              arbre.details class: "arrow-details liquid-advanced mail-preview-data" do
                arbre.summary do
                  arbre.span I18n.t("attributes.liquid_data_preview_yaml")
                end
                arbre.div class: "liquid-advanced-body" do
                  translated_input(form, :liquid_data_preview_yamls,
                    locale: locale,
                    label: false,
                    as: :text,
                    hint: I18n.t("formtastic.hints.liquid_data_preview_html").html_safe,
                    input_html: {
                      data: { mode: "yaml", code_editor_target: "editor", max_height: "24em" },
                      name: "#{param_key}[liquid_data_preview_yamls][#{locale}]"
                    })
                end
              end
            end
          end
        end
      end
    end
  end

  def invoice_name_placeholder(record, locale)
    I18n.with_locale(locale) {
      name = record.public_name.presence || record.name
      [ invoice_name_prefix(record), name ].compact_blank.join(": ")
    }
  end

  def invoice_name_prefix(record)
    case record
    when Depot then Depot.model_name.human
    when DeliveryCycle then Delivery.model_name.human(count: 2)
    else record.class.model_name.human
    end
  end

  def invoice_name_prefixes(record)
    Current.org.languages.index_with { |locale|
      I18n.with_locale(locale) { invoice_name_prefix(record) }
    }
  end

  def translated_input(form, attr, options = {})
    locales = Array(options.delete(:locale) || Current.org.languages)
    input_html = options.delete(:input_html) || {}
    label_option = options.delete(:label)
    placeholder_option = options.delete(:placeholder)
    locales.each do |locale|
      klass = form.object.class.name.underscore.gsub("/", "_")
      label =
        if label_option == false
          false
        else
          label_option&.call(locale)
            || label_with_language(
              form.object.class.human_attribute_name(attr.to_s.singularize),
              locale)
        end
      placeholder = if placeholder_option&.respond_to?(:call)
        placeholder_option.call(locale)
      else
        placeholder_option
      end

      has_value_option = input_html.key?(:value)
      value_option = input_html[:value]
      value =
        if value_option&.respond_to?(:call)
          value_option.call(locale)
        elsif has_value_option
          value_option
        else
          raw_value = form.object.send(attr)[locale]
          raw_value.respond_to?(:to_editor_html) ? raw_value.to_editor_html : raw_value
        end
      input_class = "#{klass}_#{attr.to_s.singularize}" unless options[:as] == :action_text
      form.input "#{attr.to_s.singularize}_#{locale}".to_sym, {
        label: label,
        placeholder: placeholder,
        input_html: {
          class: input_class
        }.merge(input_html).merge(value: value)
      }.deep_merge(options)
    end
  end

  def language_input(form)
    if Current.org.languages.many?
      form.input :language,
        collection: Current.org.languages.map { |l| [ t("languages.#{l}"), l ] },
        prompt: true
    end
  end

  def countries_collection(codes = [])
    countries = ISO3166::Country.all
    countries.select! { |c| c.alpha2.in? codes } if codes.any?
    countries.map { |country|
      [ country.translations[I18n.locale.to_s], country.alpha2 ]
    }.sort_by { |(name, code)| ActiveSupport::Inflector.transliterate name }
  end

  def catalog_price_placeholder(price)
    return if price.nil?

    decimal = price.to_d
    if decimal == decimal.to_i
      decimal.to_i.to_s
    else
      decimal.to_s("F").sub(/0+\z/, "").sub(/\.\z/, "")
    end
  end

  def catalog_price_form_value(current, default)
    return if current.nil?
    return if !default.nil? && current.to_d == default.to_d

    current
  end

  def catalog_price_input_html(current, default)
    {
      value: catalog_price_form_value(current, default) || "",
      placeholder: catalog_price_placeholder(default),
      data: { form_reset_target: "input", form_reset_placeholder: "price" }
    }
  end

  def catalog_basket_size_price_input_html(basket)
    if basket.delivery&.basket_size_price_percentage?
      { data: { form_reset_target: "input" } }
    else
      catalog_price_input_html(basket.basket_size_price, basket.basket_size&.price)
    end
  end

  def form_modes_collection
    Organization::INPUT_FORM_MODES.map { |mode| [ t("form_modes.#{mode}"), mode ] }
  end

  def label_with_language(txt, locale)
    if Current.org.languages.many?
      txt += " (#{I18n.t("languages.#{locale}")})"
    end
    txt
  end

  def member_order_priorities_collection
    [
      [ t("member_order.priorities.first"), 0 ],
      [ t("member_order.priorities.default"), 1 ],
      [ t("member_order.priorities.last"), 2 ]
    ]
  end

  def member_order_modes_collection(klass)
    klass::MEMBER_ORDER_MODES.map { |mode|
      [ t("member_order.modes.#{mode}"), mode ]
    }
  end

  def word_count_wrapper(arbre, threshold:, handbook_page: :registration, handbook_anchor: "text-styling", &block)
    path = handbook_page_path(handbook_page, anchor: handbook_anchor)
    warning_html = I18n.t(
      "active_admin.resource.form.word_count_warning_html",
      count: '<b data-word-count-target="count">0</b>',
      handbook_path: path
    )
    warning_div = content_tag(:div,
      warning_html.html_safe,
      class: "word-count-warning is-hidden")

    arbre.div data: {
      controller: "word-count",
      word_count_threshold_value: threshold
    } do
      arbre.text_node "<template data-word-count-target=\"template\">#{warning_div}</template>".html_safe
      block.call
    end
  end
end
