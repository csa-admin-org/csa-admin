# frozen_string_literal: true

ActiveAdmin.register Payment do
  menu parent: :navbilling, priority: 2
  actions :all

  breadcrumb do
    if params[:action] == "new"
      [ link_to(Payment.model_name.human(count: 2), payments_path) ]
    elsif params["action"] != "index"
      links = [
        link_to(Member.model_name.human(count: 2), members_path),
        auto_link(resource.member),
        link_to(
          Payment.model_name.human(count: 2),
          payments_path(q: { member_id_eq: resource.member_id }, scope: :all))
      ]
      if params["action"].in? %W[edit]
        links << auto_link(resource)
      end
      links
    end
  end

  scope :all, default: true
  scope :import, group: :type
  scope :manual, group: :type
  scope :ignored, group: :type

  filter :during_year,
    as: :select,
    collection: -> { fiscal_years_collection }
  filter :date
  filter :id, as: :numeric
  filter :member,
    as: :select,
    collection: -> { members_collection(collection) },
    input_html: -> { searchable_select_input_html }
  filter :invoice_id, as: :numeric
  filter :currency_code,
    as: :select,
    collection: -> { currency_codes_collection },
    if: proc { feature?("local_currency") }
  filter :amount

  includes :member, :invoice
  index do
    column :id, class: "col-secondary"
    column :member, sortable: "members.name"
    column :date, ->(p) { l p.date, format: :number }, class: "text-right tabular-nums"
    column :invoice_id, ->(p) { p.invoice_id ? auto_link(p.invoice, p.invoice_id) : "–" }, class: "text-right col-secondary"
    column :amount, ->(p) { ccur(p, :amount, unit: false) }, class: "text-right tabular-nums"
    column :type, ->(p) { aligned_status_tag(p.state) }, class: "text-right"
    actions class: "col-secondary" do |payment|
      link_to_invoice_pdf(payment.invoice) if payment.invoice_id?
    end
  end

  csv do
    column :id
    column :date
    column :currency_code
    column :amount
    column(:member_id) { |p| p.member&.display_id }
    column :invoice_id
    column(:invoice_date) { |p| p.invoice&.date }
    column(:invoice_entity) { |p|
      if type = p.invoice&.entity_type
        t_invoice_entity_type(type)
      end
    }
    column(:state) { |p| t("states.payment.#{p.state}") }
  end

  sidebar :total, only: :index, if: -> { params[:q] } do
    side_panel t(".total") do
      all = collection.unscope(:includes).offset(nil).limit(nil)
      div number_line(t(".amount"), cur(all.sum(:amount)))
    end
  end

  sidebar :no_automatic_payments_processing_warning, only: :index, if: -> { !Current.org.bank_connection? } do
    settings_action = link_to organization_path(anchor: "bank_connection"), title: t("active_admin.resource.form.bank_connection") do
      icon "sliders-horizontal", class: "icon-5"
    end

    side_panel t(".automatic_payments_processing"), action: settings_action, class: "warning" do
      para do
        t(".no_automatic_payments_processing_warning_text_html", settings_url: organization_path(anchor: "bank_connection"))
      end
    end
  end

  sidebar :automatic_payments_processing, only: :index, if: -> { Current.org.bank_connection? } do
    bank_connection = Current.org.active_bank_connection
    settings_action = link_to organization_path(anchor: "bank_connection"), title: t("active_admin.resource.form.bank_connection") do
      icon "sliders-horizontal", class: "icon-5"
    end

    title = content_tag(:span, class: "cluster") do
      safe_join([ t(".automatic_payments_processing"), organization_settings_bank_connection_health(bank_connection) ])
    end

    panel_class = case bank_connection.effective_health_status
    when "warning" then "warning"
    when "errored" then "alert"
    end

    side_panel title, action: settings_action, class: panel_class do
      settings_url = organization_path(anchor: "bank_connection")
      case bank_connection.effective_health_status
      when "warning"
        para do
          if bank_connection.ebics_no_data_warning?
            t(".automatic_payments_processing_no_data_warning_html",
              report: bank_connection.ebics_payment_report_format,
              settings_url: settings_url)
          else
            t(".automatic_payments_processing_warning_html", settings_url: settings_url)
          end
        end
      when "errored"
        text_node bank_connection_error(
          t(".automatic_payments_processing_errored_html", settings_url: settings_url))
      else
        para do
          t(".automatic_payments_processing_text")
        end
      end
    end
  end

  sidebar :import, only: :index, if: -> { authorized?(:import, Payment) && Current.org.manual_payment_import? } do
    side_panel t(".import") do
      render("active_admin/payments/import")
    end
  end

  sidebar_handbook_link("billing#payments")

  collection_action :import, method: :post do
    authorize!(:import, Payment)
    if Billing.import_payments(params.require(:file))
      redirect_to collection_path, notice: t(".flash.notice")
    else
      redirect_to collection_path, alert: t(".flash.alert")
    end
  end

  show do |payment|
    columns do
      column do
        if payment.invoice_id?
          panel auto_link(payment.invoice), icon: "eye", action: icon_file_link(:pdf, pdf_invoice_path(payment.invoice), target: "_blank") do
            div class: "panel-inset" do
              render "invoice_preview", invoice: payment.invoice
            end
          end
        else
          panel Invoice.model_name.human, icon: "eye" do
            div class: "missing-data" do
              t(".no_invoice")
            end
          end
        end
      end
      column do
        panel t(".details"), icon: "notebook-text" do
          attributes_table do
            row :id
            row :member
            row(:date) { l payment.date }
            row(:amount) { ccur(payment, :amount) }
            row(:created_at) { l(payment.created_at, format: :medium) }
            row(:created_by)
            if payment.manual? && payment.updated?
              row(:updated_at) { l(payment.updated_at, format: :medium) }
              row(:updated_by)
            end
            if payment.ignored?
              row(:ignored_at) { l(payment.ignored_at, format: :medium) }
              row(:ignored_by)
            end
          end
        end

        active_admin_comments_for(payment)
      end
    end
  end


  action_item :ignore, only: :show, if: -> { authorized?(:ignore, resource) } do
    action_button t(".ignore"), ignore_payment_path(resource), icon: "circle-off", class: "destructive"
  end

  action_item :unignore, only: :show, if: -> { authorized?(:unignore, resource) } do
    action_button t(".unignore"), unignore_payment_path(resource), icon: "circle-check-big"
  end

  member_action :ignore, method: :post do
    resource.ignore!
    redirect_to payment_path(resource)
  end

  member_action :unignore, method: :post do
    resource.unignore!
    redirect_to payment_path(resource)
  end

  form do |f|
    invoice_locked = f.object.persisted? || params[:invoice_id].present?
    invoice_contextual = f.object.invoice_id? && !invoice_locked
    payment_form_data = if invoice_contextual
      {
        controller: "payment-form",
        payment_form_invoice_member_id_value: f.object.invoice.member_id
      }
    end

    f.inputs t(".details"), icon: "notebook-text", data: payment_form_data do
      if invoice_locked
        f.input :member_id, as: :hidden
      end
      f.input :member,
        collection: members_collection(featured: Payment.all),
        prompt: true,
        input_html: searchable_select_input_html(
          disabled: invoice_locked,
          data: (invoice_contextual ? { action: "payment-form#clearInvoice", payment_form_target: "member" } : {})
        )
      if f.object.invoice_id?
        f.input :invoice_id,
          as: :hidden,
          input_html: { data: (invoice_contextual ? { payment_form_target: "invoiceInput" } : {}) }
        f.input :invoice,
          collection: [ f.object.invoice ],
          include_blank: false,
          input_html: { disabled: true },
          wrapper_html: { data: (invoice_contextual ? { payment_form_target: "invoice" } : {}) }
      end
      f.input :date, as: :date_picker, prompt: true
      if feature?("local_currency")
        f.input :currency_code, collection: currency_codes_collection,
          include_blank: false,
          required: false,
          input_html: { disabled: invoice_locked }
      end
      f.input :amount, as: :number, step: 0.01, min: -99999.99, max: 99999.99
      unless f.object.persisted?
        f.input :comment, as: :text, input_html: { rows: 4 }
      end
    end
    f.actions
  end

  permit_params(*%i[member_id invoice_id date currency_code amount comment])

  before_build do |payment|
    if params[:invoice_id]
      invoice = Invoice.find(params[:invoice_id])
      payment.invoice = invoice
      payment.member = invoice.member
    else
      member_id = params[:member_id].presence || referer_filter(:member_id)
      invoice_id = referer_filter(:invoice_id) || smart_referer_context["invoice_id"]
      payment.member_id ||= member_id || smart_referer_context["member_id"]
      if invoice = Invoice.find_by(id: invoice_id)
        payment.invoice = invoice if member_id.blank? || invoice.member_id == payment.member_id
      end
    end
    payment.date ||= Date.current
    payment.amount ||= params[:amount] || 0
  end

  after_create do |payment|
    if payment.persisted? && payment.comment.present?
      ActiveAdmin::Comment.create!(
        resource: payment,
        body: payment.comment,
        author: current_admin,
        namespace: "root")
    end
  end

  controller do
    include TranslatedCSVFilename
    include ApplicationHelper

    def apply_sorting(chain)
      super(chain).joins(:member).merge(Member.order_by_name)
    end
  end

  order_by("members.name") do |clause|
    Member
      .order_by_name(clause.order)
      .order_values
      .join(" ")
  end

  config.sort_order = "date_desc"
end
