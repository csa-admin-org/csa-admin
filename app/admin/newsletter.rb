# frozen_string_literal: true

ActiveAdmin.register Newsletter do
  menu parent: :email, priority: 1

  filter :id
  filter :subject_cont,
    label: -> { Newsletter.human_attribute_name(:subject) },
    as: :string
  filter :template
  filter :segment,
    as: :select,
    collection: -> { Newsletter::Segment.order_by_title },
    label: -> { Newsletter::Segment.model_name.human }
  filter :sent_at

  scope :all, default: true
  scope :draft, group: :state
  scope :scheduled, group: :state
  scope :sent, group: :state

  action_item :segments, only: :index, if: -> { authorized?(:create, Newsletter::Segment) } do
    action_link Newsletter.human_attribute_name(:audience), newsletter_segments_path, icon: "users"
  end
  action_item :templates, only: :index do
    action_link Newsletter::Template.model_name.human(count: 2), newsletter_templates_path, icon: "notepad-text"
  end

  includes :publication
  index download_links: false do
    column :id, class: "col-secondary"
    column :subject, ->(n) {
      span class: "cluster" do
        span n.subject
        if n.can_withdraw_publication?
          span title: t("active_admin.resource.show.publication"),
            class: "is-static is-faint" do
            icon "rss", class: "icon-4-5"
          end
        end
      end
    }, sortable: true
    column :audience, ->(n) { n.audience_name }, class: "col-secondary"
    column :sent_at, ->(n) {
      span class: "is-nowrap" do
        if n.sent?
          I18n.l(n.sent_at.to_date, format: :short)
        elsif n.scheduled?
          span class: "status-tag", data: { status: "scheduled" } do
            span { icon("clock", class: "icon-3") }
            span { l(n.scheduled_at.to_date, format: :short) }
          end
        else
          aligned_status_tag(:draft)
        end
      end
    }, class: "text-right"
    actions class: "col-secondary" do |newsletter|
      link_to new_newsletter_path(newsletter_id: newsletter.id), title: t(".duplicate") do
        icon "copy", class: "icon-5"
      end
    end
  end

  sidebar_handbook_link("newsletters")

  show do |newsletter|
    columns do
      column "data-controller" => "iframe" do
        Current.org.languages.each do |locale|
          title = t(".preview")
          title += " (#{t("languages.#{locale}")})" if Current.org.languages.many?
          panel title, icon: "eye" do
            div class: "iframe-wrapper" do
              iframe(
                srcdoc: mail_preview_srcdoc(newsletter.mail_preview(locale)),
                sandbox: mail_preview_iframe_sandbox,
                scrolling: "no",
                class: "mail_preview",
                id: "mail_preview_#{locale}",
                "data-iframe-target" => "iframe")
            end
          end
        end
      end
      column do
        if newsletter.scheduled?
          panel nil, class: "scheduled-newsletter-panel" do
            div class: "cluster" do
              span { icon("calendar-clock", class: "icon-6") }
              span(class: "is-grow") { t(".newsletter_scheduled_at_html", on: l(newsletter.scheduled_at.to_date, format: :short)) }
              if authorized?(:unschedule, newsletter)
                span {
                  button_to unschedule_newsletter_path(newsletter), method: :put, class: "scheduled-newsletter-cancel", form: { class: "cluster" }, data: { confirm: t(".confirm") } do
                    icon("circle-x", class: "icon-6")
                  end
                }
              end
            end
          end
        end
        panel t(".details"), icon: "notebook-text" do
          attributes_table do
            row(:id)
            case newsletter.state
            when "sent", "processing"
              row(:sent_at) { I18n.l(newsletter.sent_at, format: :medium) }
              row(:sent_by) { newsletter.sent_by&.name }
            when "draft", "scheduled"
              row(:updated_at) { I18n.l(newsletter.updated_at, format: :medium) }
            end
          end
        end

        if publication = newsletter.publication
          panel t(".publication"),
            icon: "rss",
            action: newsletter_publication_panel_action(publication) do
              attributes_table_for publication do
                row(:status) {
                  if publication.withdrawn?
                    aligned_status_tag(:withdrawn)
                  else
                    aligned_status_tag(:published)
                  end
                }
                if publication.withdrawn?
                  row(:withdrawn_at) { I18n.l(publication.withdrawn_at, format: :medium) }
                end
              end
            end
        end

        deliveries_count = newsletter.mail_deliveries.count
        deliveries_purged = newsletter.sent? && deliveries_count == 0
        deliveries_count = nil if deliveries_purged

        panel_title = MailDelivery.model_name.human(count: 2)
        panel_title = deliveries_purged ? panel_title : link_to(panel_title, mail_deliveries_path(newsletter_id: newsletter.id))

        panel panel_title, icon: "mails", count: deliveries_count do
          attributes_table do
            row(:audience) { newsletter.audience_name }
            row(:from) { newsletter.from || Current.org.email_default_from }
          end
          if deliveries_purged
            para t("active_admin.resources.mail_delivery.retention_notice"), class: "missing-data"
          elsif newsletter.sent?
            mail_delivery_email_stats(self, newsletter.mail_deliveries,
              path_params: { newsletter_id: newsletter.id },
              list_class: "counts")
          end
        end

        if newsletter.sent?
          panel t(".missing_deliveries"), icon: "triangle-alert" do
            if newsletter.missing_delivery_emails_allowed?
              deliveries = newsletter.deliveries_with_missing_emails
              missing_members = newsletter.missing_delivery_members
              if deliveries.any? || missing_members.any?
                missing_delivery_emails_grid(self, newsletter, deliveries: deliveries) do
                  missing_members.each do |member, emails|
                    div(class: "mail-recipient is-start") do
                      h4(class: "mail-recipient-title") { emails.join(", ") }
                      span(class: "text-sm is-muted") { "(#{auto_link(member)})".html_safe }
                      if authorized?(:deliver_missing_member, newsletter)
                        div do
                          panel_button t(".send_email"),
                            deliver_missing_member_newsletter_path(newsletter),
                            params: { member_id: member.id },
                            form: { class: "form-inline" },
                            data: { confirm: t(".confirm") }
                        end
                      end
                    end
                  end
                end
              else
                para t(".missing_deliveries_no_emails"), class: "missing-data"
              end
            else
              para t(".missing_deliveries_no_more_allowed"), class: "missing-data"
            end
          end
        end

        render "active_admin/attachments/panel", attachments: newsletter.attachments
      end
    end
  end

  form data: {
    turbo: false,
    controller: "code-editor form-select-hidder auto-save",
    code_editor_target: "form",
    code_editor_preview_path_value: "/newsletters/preview",
    auto_save_target: "form",
    action: "change->auto-save#saveToLocalStorage lexxy:change->auto-save#saveToLocalStorage submit->auto-save#clearLocalStorage"
  } do |f|
    newsletter = f.object
    div class: "admin-auto-save-warning", data: { "auto-save-target" => "warningMessage" } do
      t("newsletters.auto_save_recovered")
    end
    f.semantic_errors :base
    f.inputs t(".details"), icon: "notebook-text" do
      f.input :id, as: :hidden
      translated_input(f, :subjects,
        hint: t("formtastic.hints.liquid_html"),
        input_html: {
          data: { action: "code-editor#updatePreview" }
        })
    end

    f.inputs MailDelivery.model_name.human(count: 2), icon: "send-horizontal" do
      f.input :audience, collection: newsletter_audience_collection(f.object), prompt: true

      f.input :from,
        as: :string,
        placeholder: Current.org.email_default_from.html_safe,
        hint: t("formtastic.hints.newsletter.from_html", domain: Current.org.domain)

      f.input :scheduled_at, as: :date_picker, input_html: { min: Date.tomorrow }
    end

    f.inputs Attachment.model_name.human(count: 2), icon: "paperclip",
      action: handbook_icon_link("newsletters", anchor: "attachments") do
      render partial: "active_admin/attachments/form", locals: { f: f }
    end

    f.inputs t(".content"), icon: "notebook-pen" do
      f.input :template,
        prompt: true,
        include_blank: false,
        input_html: {
          data: { action: "form-select-hidder#toggle code-editor#updatePreview" }
        }

      f.semantic_fields_for :blocks do |b|
        b.object.validate
        b.input :id, as: :hidden
        b.input :block_id, as: :hidden
        b.input :template_id, as: :hidden
        public_only = b.object.public_content? && b.object.public_feed?
        block_catalog = Liquid::VariableCatalog.for_newsletter_block(public_only: public_only)
        translated_input(b, :contents,
          as: :action_text,
          label: ->(locale) {
            label = b.object.titles[locale] || b.object.block_id.titleize
            label_with_language(label, locale)
          },
          hint: newsletter_block_content_hint(b.object),
          wrapper_html: {
            data: {
              form_select_hidder_target: "element",
              element_id: b.object.template_id
            },
            style: ("display: none" unless b.object.template_id == f.object.template.id)
          },
          input_html: liquid_lexxy_input_html(
            preset: "newsletter_block",
            catalog: block_catalog,
            surface: "newsletter_block",
            public_only: public_only,
            blocks: true,
            data: { action: "lexxy:change->code-editor#updatePreview" }
          ).merge(
            value: ->(locale) {
              raw_value = b.object.contents[locale]
              html = raw_value.respond_to?(:to_editor_html) ? raw_value.to_editor_html : raw_value
              Liquid::LexxyCodec.to_editor_html(html)
            }
          ))
      end
      f.semantic_errors :blocks

      translated_input(f, :signatures,
        as: :text,
        placeholder: ->(locale) { Current.org.email_signatures[locale]&.html_safe },
        input_html: {
          rows: 3,
          data: { action: "code-editor#updatePreview" }
        })
    end
    mail_preview_inputs(self, f, newsletter)
    f.actions
  end

  permit_params(
    :from,
    :audience,
    :newsletter_template_id,
    :scheduled_at,
    *I18n.available_locales.map { |l| "subject_#{l}" },
    *I18n.available_locales.map { |l| "signature_#{l}" },
    liquid_data_preview_yamls: I18n.available_locales,
    attachments_attributes: [ :id, :file, :_destroy ],
    blocks_attributes: [
      :id,
      :block_id,
      :template_id,
      *I18n.available_locales.map { |l| "content_#{l}" }
    ])

  collection_action :preview, method: :post do
    authorize! :preview, Newsletter
    @newsletter = resource_class.new
    assign_attributes(resource, permitted_params[:newsletter])
    render json: {
      previews: Current.org.languages.index_with { |locale|
        view_context.mail_preview_srcdoc(resource.mail_preview(locale))
      }
    }
  end

  action_item :duplicate, only: :show, if: -> { authorized?(:create, resource) } do
    action_link t(".duplicate"), new_newsletter_path(newsletter_id: resource.id),
      icon: "copy"
  end

  action_item :deliveries, only: :show, if: -> { resource.mail_deliveries.exists? } do
    action_link nil, mail_deliveries_path(newsletter_id: resource.id),
      title: MailDelivery.model_name.human(count: 2),
      icon: "mails"
  end

  action_item :send_email, only: :show, if: -> { authorized?(:send_email, resource) } do
    confirm_key = resource.scheduled? ? ".newsletter.confirm_scheduled" : ".newsletter.confirm"
    action_button t(".send_email"), send_email_newsletter_path(resource),
      data: { confirm: t(confirm_key, members_count: resource.audience_segment.members.count) },
      icon: "send-horizontal"
  end

  action_item :withdraw_publication, only: :show,
    if: -> { authorized?(:withdraw_publication, resource) && resource.can_withdraw_publication? } do
    action_button t(".withdraw_publication"), withdraw_publication_newsletter_path(resource),
      data: { confirm: t(".newsletter.withdraw_publication_confirm") },
      class: "destructive",
      icon: "circle-off"
  end

  member_action :unschedule, method: :put do
    resource.unschedule!
    redirect_to resource_path
  end

  member_action :send_email, method: :post do
    resource.send!
    redirect_to resource_path, notice: t(".flash.notice")
  end

  member_action :withdraw_publication, method: :post do
    resource.withdraw_publication!
    redirect_to resource_path, notice: t(".flash.notice")
  end

  member_action :deliver_missing_member, method: :post do
    newsletter = resource
    member = Member.find(params.require(:member_id))
    newsletter.deliver_missing_member!(member)
    redirect_to resource_path, notice: t("active_admin.resources.mail_delivery.flash.notice")
  rescue Newsletter::Delivery::NotEligibleError
    redirect_to resource_path, alert: t("active_admin.resources.newsletter.flash.deliver_missing_member_alert")
  end

  order_by(:sent_at) do |clause|
    [
      clause.to_sql,
      "NULLS #{clause.order == "desc" ? "FIRST" : "LAST"}",
      ", scheduled_at #{clause.order}"
    ].join(" ")
  end

  order_by(:subject) do |clause|
    config
      .resource_class
      .order_by_subject(clause.order)
      .order_values
      .join(" ")
  end

  order_by(:audience) do |clause|
    config
      .resource_class
      .order_by_audience_name(clause.order)
      .order_values
      .join(" ")
  end

  controller do
    before_build do |resource|
      if newsletter = Newsletter.find_by(id: params[:newsletter_id])
        resource.subjects = newsletter.subjects
        resource.audience = newsletter.audience
        resource.template = newsletter.template
        resource.blocks = newsletter.blocks.map { |b| b.id = nil; b }
      else
        resource.template ||= Newsletter.last&.template || Newsletter::Template.first
      end
    end

    def apply_sorting(chain)
      params[:order] ||= "sent_at_desc" if params[:scope].in?([ nil, "all", "sent" ])
      super
    end

    def assign_attributes(resource, attributes)
      attrs = Array(attributes).first
      template_id = attrs[:newsletter_template_id]

      if attrs[:blocks_attributes]
        if params[:action] == "preview"
          attrs[:blocks_attributes].select! { |_, v| v[:template_id] == template_id }
          attrs[:blocks_attributes].each { |_, v| v.delete(:id) }
        else
          attrs[:blocks_attributes].each do |_, v|
            unless v[:template_id] == template_id
              v[:_destroy] = true
            end
          end
        end
      end

      if params[:action] == "preview"
        attrs.delete(:attachments_attributes)
      end

      super resource, [ attrs ]
    end
  end
end
