# frozen_string_literal: true

ActiveAdmin.register BasketComplement do
  menu parent: :other, priority: 9, label: -> { t("active_admin.menu.basket_complements") }
  actions :all, except: [ :show ]

  scope :all
  scope :visible, group: :visibility, default: true
  scope :hidden, group: :visibility

  includes :current_deliveries, :future_deliveries, :shop_product_variant
  index download_links: false do
    column :id
    column :name, ->(bc) { display_name_with_public_name(bc) }, sortable: true
    column :price, ->(bc) { cur(bc.price, precision: 3) }, class: "text-right tabular-nums is-nowrap"
    column :annual_price, ->(bc) {
      if bc.deliveries_count.positive?
        deliveries_based_price_info(bc.price, bc.billable_deliveries_counts)
      end
    }, class: "text-right tabular-nums is-nowrap"
    column :deliveries, ->(bc) {
      deliveries_count_range_with_absences(bc.deliveries_counts, bc.absences_included_counts)
    }, class: "text-right tabular-nums is-nowrap"
    column Current.org.current_fiscal_year, ->(bc) {
      link_to bc.current_deliveries.size, deliveries_path(
        q: {
          basket_complements_id_eq: bc.id,
          during_year: Current.org.current_fiscal_year.year
        },
        scope: :all)
    }, class: "text-right tabular-nums"
    column Current.org.fiscal_year_for(1.year.from_now), ->(bc) {
      link_to bc.future_deliveries.size, deliveries_path(
        q: {
          basket_complements_id_eq: bc.id,
          during_year: Current.org.current_fiscal_year.year + 1
        },
        scope: :all)
    }, class: "text-right tabular-nums"
    if feature?("activity")
      column activities_human_name,
        ->(bc) { bc.activity_participations_demanded_annually },
        class: "text-right tabular-nums",
        sortable: :activity_participations_demanded_annually
    end
    column :visible, ->(bc) { aligned_status_tag(bc.visible?) }, class: "text-right"
    actions
  end

  form do |f|
    f.inputs t(".details"), icon: "notebook-text" do
      render partial: "public_name", locals: { f: f, resource: resource, context: self }
    end

    catalog_price_memberships_warning(self, f.object)

    f.inputs t(".billing"), icon: "banknotes" do
      f.input :price,
        min: 0,
        hint: f.object.persisted?,
        label: BasketComplement.human_attribute_name(:price_per_delivery)
      if feature?("activity")
        f.input :activity_participations_demanded_annually,
          label: BasketSize.human_attribute_name(:activity_participations_demanded_annually),
          as: :number,
          step: 1,
          min: 0
      end
    end

    f.inputs Delivery.human_attribute_name(:sheets), icon: "file-spreadsheet",
      action: handbook_icon_link("deliveries", anchor: "delivery-sheets") do
      f.input :display_in_delivery_sheets,
        as: :boolean,
        hint: t("formtastic.hints.basket_complement.display_in_delivery_sheets")
    end

    f.inputs Admin.human_attribute_name(:notifications), icon: "mail-check",
      action: handbook_icon_link("deliveries", anchor: "complement-notifications") do
      f.input :emails, as: :string
      f.input :notify_days_before_delivery, as: :number, input_html: { min: 0 }
      language_input(f)
    end

    f.inputs t("active_admin.resource.show.member_new_form"), icon: "form",
      action: handbook_icon_link("registration", anchor: "basket-complements"),
      "data-controller" => "form-details-preview",
      "data-form-details-preview-url-value" => form_details_preview_basket_complements_path do
      form_details = form_details_preview_prepare(f.object)
      f.input :member_order_priority,
        collection: member_order_priorities_collection,
        as: :select,
        prompt: true,
        hint: t("formtastic.hints.organization.member_order_priority_html")
      f.input :visible, as: :select, include_blank: false
      translated_input(f, :form_details,
        hint: t("formtastic.hints.basket_complement.form_detail"),
        input_html: { data: { form_details_preview_target: "input" } },
        placeholder: ->(locale) {
          I18n.with_locale(locale) {
            basket_complement_details(form_details, force_default: true)
          }
        })
      text_node form_details_preview_frame(
        "basket-complement",
        form_details_preview_placeholders(form_details, :basket_complement_details))
    end

    f.inputs Delivery.model_name.human(count: 2), icon: "calendar",
      action: handbook_icon_link("deliveries", anchor: "basket-complements") do
      if Delivery.current_year.any?
        f.input :current_deliveries,
          label: Current.fiscal_year.to_s,
          as: :check_boxes,
          collection: Delivery.current_year,
          hint: f.object.persisted? ? t("formtastic.hints.basket_complement.current_deliveries_html") : nil
      end
      if Delivery.future_year.any?
        f.input :future_deliveries,
          label: Current.org.next_fiscal_year.to_s,
          as: :check_boxes,
          collection: Delivery.future_year,
          hint: f.object.persisted?
      end
    end

    f.actions
  end

  permit_params(
    :price,
    :activity_participations_demanded_annually,
    :visible,
    :display_in_delivery_sheets,
    :member_order_priority,
    :emails,
    :notify_days_before_delivery,
    :language,
    *I18n.available_locales.map { |l| "public_name_#{l}" },
    *I18n.available_locales.map { |l| "admin_name_#{l}" },
    *I18n.available_locales.map { |l| "form_detail_#{l}" },
    current_delivery_ids: [],
    future_delivery_ids: [])

  collection_action :form_details_preview, method: :get do
    authorize! :read, BasketComplement
    placeholders = helpers.form_details_preview_placeholders(
      helpers.form_details_preview_basket_complement(params[:basket_complement]),
      :basket_complement_details)
    render html: helpers.form_details_preview_frame("basket-complement", placeholders)
  end

  controller do
    include TranslatedCSVFilename
    include MembersHelper

    def scoped_collection
      super.kept
    end
  end

  order_by(:name) do |clause|
    config
      .resource_class
      .order_by_name(clause.order)
      .order_values
      .join(" ")
  end

  config.filters = false
  config.sort_order = "name_asc"
  config.paginate = false
end
