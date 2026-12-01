# frozen_string_literal: true

ActiveAdmin.register DeliveryCycle do
  menu false

  breadcrumb do
    links = [ link_to(Delivery.model_name.human(count: 2), deliveries_path) ]
    if params[:action] != "index"
      links << link_to(DeliveryCycle.model_name.human(count: 2), delivery_cycles_path)
    end
    if params["action"].in? %W[edit]
      links << auto_link(resource)
    end
    links
  end

  filter :name_cont,
    label: -> { DeliveryCycle.human_attribute_name(:name) },
    as: :string
  filter :depots, as: :select,  collection: -> { admin_depots_collection }

  includes :depots
  index download_links: false do
    column :id
    column :name, ->(dc) { link_to display_name_with_public_name(dc), dc }, sortable: true
    if DeliveryCycle.prices?
      column :price, ->(d) { cur(d.price) }, class: "text-right tabular-nums is-nowrap"
    end
    column :next_delivery, ->(dc) { auto_link dc.next_delivery }, class: "text-right is-nowrap"
    current_fy = Current.org.current_fiscal_year
    next_fy = Current.org.next_fiscal_year
    column current_fy, ->(dc) {
      deliveries_count_range_with_absences(dc.deliveries_count_for(current_fy.year), dc.absences_included_annually)
    }, class: "text-right is-nowrap"
    column next_fy, ->(dc) {
      deliveries_count_range_with_absences(dc.deliveries_count_for(next_fy.year), dc.absences_included_annually)
    }, class: "text-right is-nowrap"
    if DeliveryCycle.visible?
      column :visible, ->(dc) { aligned_status_tag(dc.visible?) }, class: "text-right"
    else
      column "", ->(dc) { aligned_status_tag(:primary) if dc.primary? }, class: "text-right"
    end
    actions
  end

  sidebar :info, only: :index do
    side_panel t(".info"), action: handbook_icon_link("deliveries", anchor: "delivery-cycles") do
      para t(".delivery_cycle_info")
    end
  end

  show do |dc|
    columns do
      column do
        deliveries_panel = ->(title, deliveries) {
          panel title, icon: "calendar-days", count: deliveries.count do
            if deliveries.any?
              table_for deliveries, class: "table-auto" do
                column "#", ->(d) { delivery_number_tag(d) }, class: "w-px text-right"
                column t("delivery.cweek_label"), ->(d) { delivery_cweek_tag(d) }, class: "w-px text-right"
                column t("attributes.day"), ->(d) { I18n.t("date.day_names")[d.date.wday] }, class: "text-right"
                column t("attributes.date"), ->(d) {
                  auto_link d, l(d.date, format: :day_month), data: { "table-row-action": "show" }
                }, class: "text-right"
                unless Current.fiscal_year.standard?
                  column t("attributes.year"), ->(d) { d.date.year }, class: "text-right"
                end
              end
            else
              div(class: "missing-data") { t("active_admin.empty") }
            end
          end
        }

        deliveries_panel.call(deliveries_current_year_title, dc.current_deliveries)
        deliveries_panel.call(deliveries_next_year_title, dc.future_deliveries)
      end

      column do
        panel t(".details"), icon: "notebook-text" do
          attributes_table do
            row :id
            row(:name) { dc.public_name }
            if dc.public_name?
              row(:admin_name) { dc.name }
            end
          end
        end

        panel t("active_admin.resource.form.visibility"), icon: "eye", action: handbook_icon_link("deliveries", anchor: "depot-availability") do
          if DeliveryCycle.visible?
            attributes_table do
              row(:visible) { aligned_status_tag(dc.visible?) }
            end
          end
          table_for dc.depots, class: (DeliveryCycle.visible? ? "dashboard-section" : nil) do
            column Depot.model_name.human, ->(d) {
              auto_link d, data: { "table-row-action": "show" }
            }, class: "text-start"
            column :visible, ->(d) { aligned_status_tag(d.visible?) }, class: "text-right"
          end
        end

        if DeliveryCycle.visible?
          panel t(".member_new_form"), icon: "form", action: handbook_icon_link("registration", anchor: "delivery-cycles") do
            attributes_table do
              row(:member_order_priority)
              if dc.visible?
                row(:form_detail) { delivery_cycle_details(dc) }
              end
            end
          end
        end

        panel t(".billing"), icon: "banknotes" do
          attributes_table do
            row(:price) { cur(dc.price) }
            row(:invoice_name) { dc.invoice_name }
            if feature?("absence")
              row(:absences_included_annually) { dc.absences_included_annually }
            end
          end
        end

        panel t("delivery_cycle.settings"), icon: "sliders-horizontal" do
          attributes_table do
            row(:wdays) {
              if dc.wdays.size == 7
                t("active_admin.scopes.all")
              else
                dc.wdays.map { |d| t("date.day_names")[d].capitalize }.to_sentence
              end
            }
            if dc.first_cweek?
              row(:first_cweek) { dc.first_cweek }
            end
            if dc.last_cweek?
              row(:last_cweek) { dc.last_cweek }
            end
            if dc.first_cweek? && dc.last_cweek?
              row(:exclude_cweek_range) { aligned_status_tag(dc.exclude_cweek_range?) }
            end
            unless dc.all_week_numbers?
              row(:week_numbers) { t("delivery_cycle.week_numbers.#{dc.week_numbers}") }
            end
          end
        end

        panel DeliveryCycle::Period.model_name.human(count: 2), icon: "calendar-range" do
          table_for dc.periods.order(:from_fy_month) do
            column t("delivery_cycle.period.fy_months"), ->(p) {
              from_month = fy_month_name(p.from_fy_month)
              to_month = fy_month_name(p.to_fy_month)
              if p.from_fy_month == p.to_fy_month
                from_month
              else
                [ from_month, to_month ].join(" – ")
              end
            }, class: "is-nowrap"
            column Delivery.model_name.human(count: 2), ->(p) {
              t("delivery_cycle.results.#{p.results}")
            }, class: "text-right"
          end
        end

        active_admin_comments_for(dc)
      end
    end
  end

  form do |f|
    if f.object.persisted? && Delivery.current_year_ongoing? && f.object.current_year_memberships?
      current_memberships_count = f.object.memberships.current_year.count
      warning_pane do
        t("active_admin.resources.delivery_cycle.ongoing_fiscal_year_warning_html", year: Current.fiscal_year, count: current_memberships_count).html_safe
      end
    end

    f.inputs t(".details"), icon: "notebook-text" do
      render partial: "public_name", locals: { f: f, resource: resource, context: self }
    end

    f.inputs t("active_admin.resource.form.visibility"), icon: "eye",
      action: handbook_icon_link("deliveries", anchor: "depot-availability") do
      para t("active_admin.resource.form.visibility_hint"), class: "description is-tight"
      f.input :depots,
        as: :check_boxes,
        hint: true,
        disabled: depot_ids_with_only(f.object),
        grouped_collection: admin_depots_grouped_collection
    end

    if DeliveryCycle.visible?
      f.inputs t("active_admin.resource.show.member_new_form"), icon: "form",
        action: handbook_icon_link("registration", anchor: "delivery-cycles"),
        "data-controller" => "form-details-preview",
        "data-form-details-preview-url-value" => form_details_preview_delivery_cycles_path do
        form_details = form_details_preview_prepare(f.object)
        f.input :member_order_priority,
          collection: member_order_priorities_collection,
          as: :select,
          prompt: true,
          hint: t("formtastic.hints.organization.member_order_priority_html")
        translated_input(f, :form_details,
          hint: t("formtastic.hints.delivery_cycle.form_detail"),
          input_html: { data: { form_details_preview_target: "input" } },
          placeholder: ->(locale) {
            I18n.with_locale(locale) {
              delivery_cycle_details(form_details, force_default: true)
            }
          })
        text_node form_details_preview_frame(
          "delivery-cycle",
          form_details_preview_placeholders(form_details, :delivery_cycle_details))
      end
    end

    catalog_price_memberships_warning(self, f.object)

    f.inputs t(".billing"), icon: "banknotes",
      "data-controller" => "form-invoice-name",
      "data-form-invoice-name-prefixes-value" => invoice_name_prefixes(f.object).to_json do
      f.input :price,
        min: 0,
        hint: true,
        label: DeliveryCycle.human_attribute_name(:price_per_delivery)
      translated_input(f, :invoice_names,
        required: false,
        hint: t("formtastic.hints.delivery_cycle.invoice_name"),
        input_html: { data: { form_invoice_name_target: "invoice" } },
        placeholder: ->(locale) { invoice_name_placeholder(f.object, locale) })
      if feature?("absence")
        f.input :absences_included_annually,
          hint: t("formtastic.hints.delivery_cycle.absences_included_annually_html",
            handbook: handbook_hint_link("absence", "absence-included"))
      end
    end

    f.inputs t("delivery_cycle.settings"), icon: "sliders-horizontal",
      action: handbook_icon_link("deliveries", anchor: "settings") do
      para t("formtastic.hints.delivery_cycle.settings_intro"), class: "description is-tight"
      f.input :wdays,
        as: :check_boxes,
        collection: wdays_collection,
        required: true
      div data: { controller: "cweek-range" } do
        div class: "single-line" do
          f.input :first_cweek,
            as: :select,
            collection: (1..53).to_a,
            include_blank: true,
            hint: t("formtastic.hints.delivery_cycle.first_cweek.#{Current.fiscal_year.standard? ? 'standard' : 'cross_year'}"),
            input_html: { data: { cweek_range_target: "firstCweek", action: "change->cweek-range#updateCheckboxState" } }
          f.input :last_cweek,
            as: :select,
            collection: (1..53).to_a,
            include_blank: true,
            hint: t("formtastic.hints.delivery_cycle.last_cweek.#{Current.fiscal_year.standard? ? 'standard' : 'cross_year'}"),
            input_html: { data: { cweek_range_target: "lastCweek", action: "change->cweek-range#updateCheckboxState" } }
        end
        f.input :exclude_cweek_range,
          input_html: { data: { cweek_range_target: "excludeCheckbox" }, disabled: f.object.first_cweek.blank? || f.object.last_cweek.blank? },
          hint: true
      end
      if f.object.persisted? && !f.object.all_week_numbers?
        f.input :week_numbers,
          as: :select,
          collection: week_numbers_collection,
          include_blank: false,
          wrapper_html: { class: "week-numbers-input" }
      end
    end

    f.inputs DeliveryCycle::Period.model_name.human(count: 2), icon: "calendar-range",
      action: handbook_icon_link("deliveries", anchor: "periods") do
      para t("formtastic.hints.delivery_cycle.periods_intro"), class: "description is-tight"
      f.semantic_errors :periods
      f.has_many :periods, allow_destroy: true, new_record: t("delivery_cycle.add_period"), heading: nil do |ff|
        ff.input :from_fy_month,
          as: :select,
          required: false,
          include_blank: false,
          collection: fy_months_collection,
          wrapper_html: { class: "period-months" },
          hint: fy_months_next_year_hint
        ff.input :to_fy_month,
          as: :select,
          required: false,
          include_blank: false,
          collection: fy_months_collection,
          wrapper_html: { class: "period-months" },
          hint: fy_months_next_year_hint
        ff.input :results,
          as: :select,
          collection: results_collection,
          required: false,
          include_blank: false
      end
    end

    shifts = f.object.displaced_basket_shifts
    if shifts.any?
      f.inputs class: "inputs is-danger", id: "dropped-basket-shifts", role: "alert" do
        text_node displaced_basket_shifts_confirmation(shifts)
        f.input :confirm_dropped_basket_shifts,
          as: :boolean,
          label: t("active_admin.resources.delivery_cycle.confirm_dropped_basket_shifts")
      end
    end

    f.actions
  end

  permit_params(
    :visible,
    :confirm_dropped_basket_shifts,
    :member_order_priority,
    :price, :absences_included_annually,
    :week_numbers,
    :first_cweek,
    :last_cweek,
    :exclude_cweek_range,
    *I18n.available_locales.map { |l| "public_name_#{l}" },
    *I18n.available_locales.map { |l| "admin_name_#{l}" },
    *I18n.available_locales.map { |l| "invoice_name_#{l}" },
    *I18n.available_locales.map { |l| "form_detail_#{l}" },
    wdays: [],
    depot_ids: [],
    periods_attributes: [ :id, :from_fy_month, :to_fy_month, :results, :_destroy ])

  before_build do |cycle|
    cycle.periods.build if cycle.periods.empty?
  end

  collection_action :form_details_preview, method: :get do
    authorize! :read, DeliveryCycle
    placeholders = helpers.form_details_preview_placeholders(
      helpers.form_details_preview_delivery_cycle(params[:delivery_cycle]),
      :delivery_cycle_details)
    render html: helpers.form_details_preview_frame("delivery-cycle", placeholders)
  end

  controller do
    include DeliveryCyclesHelper
    include MembersHelper

    def scoped_collection
      super.kept
    end

    def update
      assign_attributes(resource, resource_params)
      if needs_dropped_basket_shifts_confirmation?
        render :edit, status: :unprocessable_entity
      else
        super
      end
    end

    # Periods are already assigned. A second assign builds another new period,
    # and the overlap validation then rejects the save.
    def update_resource(object, *)
      status = nil
      ActiveRecord::Base.transaction do
        run_update_callbacks object do
          status = save_resource(object)
          raise ActiveRecord::Rollback unless status
        end
      end
      status
    end

    private

    def needs_dropped_basket_shifts_confirmation?
      resource.valid? &&
        resource.displaced_basket_shifts.any? &&
        !resource.confirm_dropped_basket_shifts?
    end

    def assign_attributes(resource, attributes)
      if attributes.first[:depot_ids]
        attributes.first[:depot_ids] += depot_ids_with_only(resource).map(&:to_s)
        attributes.first[:depot_ids].uniq!
      end
      super(resource, attributes)
    end
  end

  order_by(:name) do |clause|
    config
      .resource_class
      .order_by_name(clause.order)
      .order_values
      .join(" ")
  end

  config.sort_order = "name_asc"
  config.paginate = false
end
