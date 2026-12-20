# frozen_string_literal: true

ActiveAdmin.register MailTemplate do
  menu parent: :email, priority: 2
  actions :index, :show, :edit, :update

  breadcrumb do
    case params["action"]
    when "show"
      [
        link_to(MailTemplate.model_name.human(count: 2), mail_templates_path),
        link_to(resource.scope_label, mail_templates_path(scope: resource.admin_scope_name))
      ]
    when "edit", "update"
      [
        link_to(MailTemplate.model_name.human(count: 2), mail_templates_path),
        link_to(resource.scope_label, mail_templates_path(scope: resource.admin_scope_name)),
        link_to(resource.display_name, resource)
      ]
    end
  end

  scope :all, default: true
  scope :member, group: :type
  scope -> { PriceReduction.model_name.human }, :price_reduction,
    group: :type, if: -> { feature?("price_reductions") }
  scope :membership, group: :type
  scope -> { Basket.model_name.human }, :basket, group: :type
  scope -> { I18n.t("active_admin.menu.billing") }, :billing, group: :type
  scope -> { Absence.model_name.human }, :absence,
    group: :type, if: -> { feature?("absence") }
  scope -> { activity_human_name }, :activity_participation,
    group: :type, if: -> { feature?("activity") }
  scope -> { BiddingRound.model_name.human }, :bidding_round,
    group: :type, if: -> { feature?("bidding_round") }

  action_item :view, only: :index, if: -> { authorized?(:update, Organization) } do
    action_link t(".settings"), edit_organization_path(:mailer), icon: "sliders-horizontal"
  end

  action_item :deliveries, only: :show do
    action_link nil, mail_deliveries_path(mail_template_id: resource.id),
      title: MailDelivery.model_name.human(count: 2),
      icon: "mails"
  end

  index download_links: false do
    column :title, ->(mt) {
      div mt.display_name
      span mt.description, class: "is-block text-sm is-muted"
    }
    column :active, ->(mt) { aligned_status_tag(mt.active?) }, sortable: false, class: "text-right"

    actions
  end

  show do |mail_template|
    if mail_template.missing_bank_connection?
      warning_pane do
        t("active_admin.resources.mail_template.bank_connection_missing_warning_html",
          url: organization_path(anchor: "bank_connection")).html_safe
      end
    elsif mail_template.paused_due_to_bank_connection?
      warning_pane do
        t("active_admin.resources.mail_template.bank_connection_error_warning_html",
          url: organization_path(anchor: "bank_connection")).html_safe
      end
    end
    columns do
      column "data-controller" => "iframe" do
        Current.org.languages.each do |locale|
          title = t(".preview")
          title += " (#{t("languages.#{locale}")})" if Current.org.languages.many?
          panel title, icon: "eye" do
            div class: "iframe-wrapper" do
              iframe(
                srcdoc: mail_preview_srcdoc(mail_template.mail_preview(locale)),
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
        panel t(".details"), icon: "notebook-text", action: handbook_icon_link("mail_templates") do
          div class: "panel-copy is-loose" do
            para mail_template.description, class: "text-base description"
          end
          if !mail_template.active? || !mail_template.with_delivery_cycles_scope?
            attributes_table do
              row(:active) { aligned_status_tag(mail_template.active?) }
              if mail_template.delay?
                row(t("mail_template.delay_label.#{mail_template.title}")) {
                  mail_template.delay_in_days
                }
              end
            end
          else
            table_for DeliveryCycle.kept.ordered, class: "table-auto" do
              column DeliveryCycle.model_name.human, ->(dc) {
                auto_link dc, data: { "table-row-action": "show" }
              }
              column MailTemplate.human_attribute_name(:active), ->(dc) {
                aligned_status_tag(dc.id.in?(mail_template.delivery_cycle_ids))
              }, class: "text-right"
            end
          end
        end

        deliveries = mail_template.mail_deliveries
        deliveries_count = deliveries.count
        if deliveries_count > 0
          panel link_to(MailDelivery.model_name.human(count: 2), mail_deliveries_path(mail_template_id: mail_template.id)), icon: "mails", count: deliveries_count do
            mail_delivery_email_stats(self, deliveries,
              path_params: { mail_template_id: mail_template.id })
            para t("active_admin.resources.mail_delivery.retention_notice"), class: "missing-data text-sm"
          end

          if mail_template.show_missing_delivery_emails?
            panel t(".missing_deliveries"), icon: "triangle-alert" do
              missing_delivery_emails_grid(self, mail_template)
            end
          end
        end
      end
    end
  end

  form html: { autocomplete: "off" },
    data: {
      controller: "code-editor form-autofill-guard",
      code_editor_target: "form",
      code_editor_preview_path_value: "/mail_templates/preview",
      turbo: false
    } do |f|
    text_node autofill_sinks
    if f.object.missing_bank_connection?
      warning_pane do
        t("active_admin.resources.mail_template.bank_connection_missing_warning_html",
          url: organization_path(anchor: "bank_connection")).html_safe
      end
    elsif f.object.paused_due_to_bank_connection?
      warning_pane do
        t("active_admin.resources.mail_template.bank_connection_error_warning_html",
          url: organization_path(anchor: "bank_connection")).html_safe
      end
    end
    f.inputs t(".settings"), icon: "sliders-horizontal" do
      para f.object.description, class: "text-base description"
      f.input :title, as: :hidden

      div "data-controller" => "form-checkbox-toggler" do
        if mail_template.always_active?
          f.input :active,
            input_html: { disabled: true },
            required: false,
            hint: t("formtastic.hints.mail_template.always_active")
        elsif mail_template.missing_bank_connection?
          f.input :active,
            input_html: { disabled: true },
            required: false,
            hint: t("formtastic.hints.mail_template.invoice_overdue_notice")
        elsif mail_template.inactive? && mail_template.title != "invoice_overdue_notice"
          f.input :active,
            input_html: { disabled: true },
            required: false,
            hint: t("formtastic.hints.mail_template.disabled_settings")
        else
          f.input :active,
            hint: !mail_template[:active],
            input_html: {
              checked: mail_template[:active],
              data: {
                form_checkbox_toggler_target: "checkbox",
                action: "form-checkbox-toggler#toggleInput"
              }
            }
        end
        if mail_template.with_delivery_cycles_scope? && DeliveryCycle.kept.many?
          f.input :delivery_cycle_ids,
            as: :check_boxes,
            for: DeliveryCycle,
            collection: admin_delivery_cycles_collection,
            input_html: {
              data: { form_checkbox_toggler_target: "input" }
            },
            label: DeliveryCycle.model_name.human(count: 2)
        end
      end
      if mail_template.delay?
        f.input :delay_in_days,
          as: :number,
          step: 1,
          min: mail_template.zero_delay? ? 0 : 1,
          label: t("mail_template.delay_label.#{mail_template.title}"),
          hint: t("formtastic.hints.mail_template.delay_in_days.#{mail_template.title}"),
          input_html: {
            autocomplete: "off",
            autocorrect: "off",
            spellcheck: "false",
            data: { "1p_ignore": true }
          }
      end
    end
    f.inputs action: handbook_icon_link("mail_templates", anchor: "customizing") do
      translated_input(f, :subjects,
        hint: t("formtastic.hints.liquid_html"),
        input_html: {
          data: { action: "code-editor#updatePreview" }
        })
      mail_catalog = Liquid::VariableCatalog.for_mail_template(mail_template.title)
      translated_input(f, :contents,
        as: :action_text,
        hint: t("formtastic.hints.liquid_html"),
        input_html: liquid_lexxy_input_html(
          preset: "mail_template",
          catalog: mail_catalog,
          surface: "mail_template",
          title: mail_template.title,
          blocks: true,
          data: { action: "lexxy:change->code-editor#updatePreview" }
        ).merge(
          value: ->(locale) { Liquid::LexxyCodec.to_editor_html(mail_template.contents[locale]) }
        ))
    end
    mail_preview_inputs(self, f, mail_template)
    f.actions
  end

  permit_params(
    :active,
    :delay_in_days,
    *I18n.available_locales.map { |l| "subject_#{l}" },
    *I18n.available_locales.map { |l| "content_#{l}" },
    liquid_data_preview_yamls: I18n.available_locales,
    delivery_cycle_ids: [])

  collection_action :preview, method: :post do
    authorize! :preview, MailTemplate
    @mail_template = scoped_collection.where(title: params[:mail_template][:title]).first!
    resource.assign_attributes(permitted_params[:mail_template])
    render json: {
      previews: Current.org.languages.index_with { |locale|
        view_context.mail_preview_srcdoc(resource.mail_preview(locale))
      }
    }
  end

  controller do
    include OrganizationsHelper

    def scoped_collection
      scoped = end_of_association_chain
      unless feature?("activity")
        scoped = scoped.where.not(title: MailTemplate::ACTIVITY_PARTICIPATION_TITLES)
      end
      unless feature?("bidding_round")
        scoped = scoped.where.not(title: MailTemplate::BIDDING_ROUND_TITLES)
      end
      unless feature?("shop")
        scoped = scoped.where.not(title: "member_shop_depot_activated")
      end
      unless feature?("price_reductions")
        scoped = scoped.where.not(title: MailTemplate::PRICE_REDUCTION_TITLES)
      end
      unless Current.org.sepa_configured?
        scoped = scoped.where.not(title: MailTemplate::SEPA_MANDATE_TITLES)
      end
      order_clause = MailTemplate::TITLES.each_with_index.map do |title, index|
        "WHEN #{ActiveRecord::Base.connection.quote(title)} THEN #{index + 1}"
      end.join(" ")
      order_sql = "CASE title #{order_clause} ELSE #{MailTemplate::TITLES.size + 1} END"
      scoped.order(Arel.sql(order_sql))
    end

    def find_resource
      scoped_collection.where(title: params[:id]).first!
    end

    def update(options = {}, &block)
      resource.assign_attributes(permitted_params[:mail_template])
      if resource.valid? && (params.keys & %w[preview edit]).any?
        render :edit
      else
        super
      end
    end
  end

  config.filters = false
  config.sort_order = "" # use custom order defined in scoped_collection
end
