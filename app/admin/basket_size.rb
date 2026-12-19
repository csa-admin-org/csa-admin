# frozen_string_literal: true

ActiveAdmin.register BasketSize do
  menu parent: :other, priority: 10, label: -> { t("active_admin.menu.basket_sizes") }
  actions :all, except: [ :show ]

  scope :all
  scope :visible, group: :visibility, default: true
  scope :hidden, group: :visibility

  includes :memberships
  index download_links: false do
    column :id
    column :name, ->(bs) { display_name_with_public_name(bs) }, sortable: true
    column :price, ->(bs) { cur(bs.price, precision: 3) }, class: "text-right tabular-nums is-nowrap"
    column :annual_price, ->(bs) {
      if bs.price.positive?
        deliveries_based_price_info(bs.price, bs.billable_deliveries_counts)
      end
    }, class: "text-right tabular-nums is-nowrap"
    column :deliveries, ->(bs) {
      deliveries_count_range_with_absences(bs.deliveries_counts, bs.absences_included_counts)
    }, class: "text-right tabular-nums is-nowrap"
    if feature?("activity")
      column activities_human_name,
        ->(bs) { bs.activity_participations_demanded_annually },
        class: "text-right tabular-nums",
        sortable: :activity_participations_demanded_annually
    end
    if feature?("shares")
      column t("billing.shares"), ->(bs) { bs.shares_number }, class: "text-right tabular-nums", sortable: :shares_number
    end
    column :visible, ->(bs) { aligned_status_tag(bs.visible?) }, class: "text-right"
    actions
  end

  form do |f|
    f.inputs t(".details"), icon: "notebook-text" do
      render partial: "public_name", locals: { f: f, resource: resource, context: self }
    end

    catalog_price_memberships_warning(self, f.object)

    f.inputs t(".billing"), icon: "banknotes" do
      price_hint = []
      price_hint << t("formtastic.hints.basket_size.price") if f.object.persisted?
      price_hint << t("formtastic.hints.basket_size.price_zero")
      f.input :price,
        min: 0,
        hint: price_hint.join("<br/>").html_safe,
        label: BasketSize.human_attribute_name(:price_per_delivery)
      if feature?("activity")
        f.input :activity_participations_demanded_annually,
          label: BasketSize.human_attribute_name(:activity_participations_demanded_annually),
          as: :number,
          step: 1,
          min: 0
      end
      if feature?("shares")
        f.input :shares_number, as: :number, step: 1
      end
    end

    f.inputs t("active_admin.resource.show.member_new_form"), icon: "form",
      action: handbook_icon_link("registration", anchor: "basket-sizes"),
      "data-controller" => "form-details-preview",
      "data-form-details-preview-url-value" => form_details_preview_basket_sizes_path do
      form_details = form_details_preview_prepare(f.object)
      f.input :visible, as: :select, include_blank: false
      f.input :member_order_priority,
        collection: member_order_priorities_collection,
        as: :select,
        prompt: true,
        hint: t("formtastic.hints.organization.member_order_priority_html")
      translated_input(f, :form_details,
        hint: t("formtastic.hints.basket_size.form_detail"),
        input_html: { data: { form_details_preview_target: "input" } },
        placeholder: ->(locale) {
          I18n.with_locale(locale) {
            basket_size_details(form_details, force_default: true)
          }
        })
      text_node form_details_preview_frame(
        "basket-size",
        form_details_preview_placeholders(form_details, :basket_size_details))
    end

    availability_collapsed =
      f.object.always_deliverable? &&
      f.object.errors[:first_cweek].none? &&
      f.object.errors[:last_cweek].none?

    f.inputs t("active_admin.resources.basket_size.edit.availability"),
      icon: "calendar-range",
      collapsible: true,
      collapsed: availability_collapsed do
      para t("active_admin.resources.basket_size.edit.availability_hint"), class: "description"
      div class: "single-line" do
        f.input :first_cweek,
          as: :select,
          collection: (1..53).to_a,
          include_blank: true,
          hint: t("formtastic.hints.basket_size.first_cweek.#{Current.fiscal_year.standard? ? 'standard' : 'cross_year'}")
        f.input :last_cweek,
          as: :select,
          collection: (1..53).to_a,
          include_blank: true,
          hint: t("formtastic.hints.basket_size.last_cweek.#{Current.fiscal_year.standard? ? 'standard' : 'cross_year'}")
      end
    end

    f.actions
  end

  permit_params(
    :price,
    :shares_number,
    :activity_participations_demanded_annually,
    :visible,
    :member_order_priority,
    :first_cweek,
    :last_cweek,
    *I18n.available_locales.map { |l| "public_name_#{l}" },
    *I18n.available_locales.map { |l| "admin_name_#{l}" },
    *I18n.available_locales.map { |l| "form_detail_#{l}" })

  before_build do |basket_size|
    basket_size.shares_number ||= Current.org.shares_number if Current.org.feature?("shares")
  end

  collection_action :form_details_preview, method: :get do
    authorize! :read, BasketSize
    placeholders = helpers.form_details_preview_placeholders(
      helpers.form_details_preview_basket_size(params[:basket_size]),
      :basket_size_details)
    render html: helpers.form_details_preview_frame("basket-size", placeholders)
  end

  controller do
    include TranslatedCSVFilename
    include DeliveryCyclesHelper
    include MembersHelper

    def scoped_collection
      super.kept
    end
  end

  order_by(:name) do |clause|
    config
      .resource_class
      .unscoped
      .order_by_name(clause.order)
      .order_values
      .join(" ")
  end

  config.filters = false
  config.sort_order = "price_asc"
  config.paginate = false
end
