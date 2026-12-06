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
    controller: "code-editor",
    code_editor_target: "form",
    code_editor_preview_path_value: "/newsletter_templates/preview"
  } do |f|
    newsletter_template = f.object
    f.inputs t(".details"), icon: "notebook-text",
      action: handbook_icon_link("newsletters", anchor: "templates") do
      translated_input(f, :titles)
      translated_input(f, :contents,
        as: :text,
        hint: t("formtastic.hints.liquid_html"),
        input_html: {
          data: { mode: "liquid", code_editor_target: "editor" }
        })

      f.input :feed_enabled, as: :boolean,
        hint: t("formtastic.hints.newsletter/template.feed_enabled_html")

      if newsletter_template.persisted? && newsletter_template.feed_url
        li class: "input" do
          label t("active_admin.resources.newsletter_template.feed_url"), class: "label"
          div class: "inline-hints newsletter-feed-url" do
            a newsletter_template.feed_url, href: newsletter_template.feed_url, target: "_blank", rel: "noopener"
          end
        end
      end
    end
    mail_preview_inputs(self, f, newsletter_template)
    f.actions
  end

  permit_params(
    :feed_enabled,
    *I18n.available_locales.map { |l| "title_#{l}" },
    *I18n.available_locales.map { |l| "content_#{l}" },
    liquid_data_preview_yamls: I18n.available_locales)

  collection_action :preview, method: :post do
    authorize! :preview, Newsletter::Template
    @newsletter_template = resource_class.new
    resource.assign_attributes(permitted_params[:newsletter_template])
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
      resource.contents = template.contents
      resource.feed_enabled = template.feed_enabled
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
