# frozen_string_literal: true

ActiveAdmin.register BasketContent do
  menu \
    priority: 5,
    label: -> {
      label = Basket.model_name.human(count: 2)
      [
        icon("shopping-bag", title: label, class: "admin-nav-icon is-text", aria_hidden: true),
        content_tag(:span, label, class: "admin-nav-label is-primary")
      ].join.html_safe
    },
    url: -> { smart_basket_contents_path }

  breadcrumb do
    links = []
    case params[:action]
    when "new"
      links << link_to(BasketContent.model_name.human(count: 2), smart_basket_contents_path)
    when "edit"
      links << link_to(BasketContent.model_name.human(count: 2), basket_contents_path(q: { delivery_id_eq: resource.delivery_id }))
    end
    links
  end

  actions :all, except: [ :show ]

  filter :during_year,
    as: :select,
    collection: -> { fiscal_years_collection }
  filter :delivery,
    as: :select,
    collection: -> { grouped_by_date(Delivery, past: :first) }
  filter :cweek,
    as: :select,
    label: -> { Delivery.human_attribute_name(:cweek) },
    collection: -> { cweeks_collection }
  filter :product, as: :select, collection: -> { basket_content_products_collection }
  filter :producer, as: :select, collection: -> { Producer.kept }
  filter :basket_size, as: :select, collection: -> { BasketSize.ordered.paid }
  filter :depots, as: :select, collection: -> { admin_depots_collection }

  includes :depots, :delivery, :basketcontents_depots, product: :producer

  class BasketContentIndex < ActiveAdmin::Views::IndexAsTable
    include IndexDownloadHint

    def build(_page_presenter, collection)
      if (delivery = helpers.index_delivery) && collection.with_unit_price.any?
        basket_content_prices = delivery.basket_content_prices
        if basket_content_prices.any?
          panel nil do
            render partial: "active_admin/basket_contents/prices", locals: { delivery: delivery, basket_content_prices: basket_content_prices, context: self }
          end
          div class: "table-wrapper" do
            div class: "table-wrapper-content" do
              super
            end
          end
          fiscal_year_csv_hint
          return
        end
      end
      super
      fiscal_year_csv_hint
    end

    def fiscal_year_csv_hint
      return if helpers.request.query_parameters.dig(:q, :delivery_id_eq).blank?

      index_download_hint(I18n.t("active_admin.resources.basket_content.csv_fiscal_year_hint",
        delivery: Delivery.model_name.human))
    end
  end

  index as: BasketContentIndex, download_links: -> {
    request.query_parameters.dig(:q, :delivery_id_eq).present? ? [ :csv, :xlsx ] : [ :csv ]
  }, title: -> {
    title = BasketContent.model_name.human(count: 2)
    if (delivery = index_delivery)
      title += " – #{delivery.display_name}"
    end
    title
  } do
    unless params.dig(:q, :delivery_id_eq).present?
      column :delivery, ->(bc) { link_to bc.delivery.display_name(format: :number), bc.delivery }, class: "is-nowrap", sortable: :delivery_date
    end
    column :product, ->(bc) {
      display_with_unit_price(bc.unit_price, bc.unit) {
        display_with_external_url(bc.product.name, bc.product.url)
      }
    }, class: "is-nowrap", sortable: :product_name
    unless params.dig(:q, :basket_size_eq).present?
      column :qt, ->(bc) {
        display_with_price(bc.unit_price, bc.quantity) {
          display_total_quantity(bc)
        }
      }, class: "text-right is-nowrap"
    end
    basket_sizes =
      if params.dig(:q, :basket_size_eq).present?
        BasketSize.ordered.paid.where(id: params.dig(:q, :basket_size_eq))
      elsif (delivery_id = params.dig(:q, :delivery_id_eq)).present?
        sizes =
          BasketSize
            .joins(:baskets)
            .where(baskets: { delivery_id: delivery_id })
            .distinct.paid.ordered
        sizes.any? ? sizes : BasketSize.ordered.paid
      else
        BasketSize.ordered.paid
      end
    basket_sizes.each do |basket_size|
      column basket_size.name, ->(bc) {
        display_with_price(bc.unit_price, bc.basket_quantity(basket_size)) {
          if authorized?(:update, bc) && params.dig(:q, :delivery_id_eq).present?
            display_basket_quantity_editable(bc, basket_size)
          else
            display_basket_quantity(bc, basket_size)
          end
        }
      }, class: "text-right is-nowrap"
    end
    column :depots, ->(bc) { display_depots(bc.depots) }, class: "text-right"
    actions
  end

  action_item :product, only: :index do
    action_link BasketContent::Product.model_name.human(count: 2), basket_content_products_path, icon: "sprout"
  end

  csv do
    column(:date) { |bc| bc.delivery.date.to_s }
    column(:month) { |bc| t("date.month_names")[bc.delivery.date.month] }
    column(:wday) { |bc| t("date.day_names")[bc.delivery.date.wday] }
    column(:product) { |bc| bc.product.name }
    column(:producer) { |bc| bc.product.producer&.name }
    column(:unit) { |bc| t("units.#{bc.unit}.flex") }
    column(:unit_price) { |bc| cur(bc.unit_price) }
    column(:quantity) { |bc| bc.quantity }
    BasketSize.paid.ordered.each do |basket_size|
      column("#{basket_size.name} - #{Basket.model_name.human(count: 2)}") { |bc|
        bc.baskets_count(basket_size)
      }
      column("#{basket_size.name} - #{t("attributes.quantity")}") { |bc|
        bc.basket_quantity(basket_size)
      }
      column("#{basket_size.name} - #{BasketContent.human_attribute_name(:price)}") { |bc|
        display_price bc.unit_price, bc.basket_quantity(basket_size)
      }
    end
    column(:depots) { |bc| display_depots(bc.depots) }
  end

  config.sidebar_sections.find { |section| section.name == "filters" }.options[:priority] = 0

  sidebar :producers, only: :index, priority: 1, if: -> { index_delivery_producer_prices.any? } do
    side_panel Producer.model_name.human(count: 2) do
      rows = index_delivery_producer_prices
      div class: "bc-producer-totals" do
        rows.each do |row|
          div class: "bc-producer-total" do
            span row.producer.name, class: "bc-producer-total-name"
            span class: "bc-producer-total-figures" do
              span number_to_percentage(row.percentage, precision: 0), class: "bc-producer-total-percentage text-xs"
              span cur(row.price, unit: false), class: "bc-producer-total-price"
            end
          end
        end
        div class: "bc-producer-total is-total" do
          span t(".total"), class: "bc-producer-total-name"
          span cur(rows.sum(&:price), unit: :prefix), class: "bc-producer-total-price"
        end
      end
    end
  end

  sidebar :total, only: :index, if: -> {
    params.dig(:q, :product_id_eq).present? && params.dig(:q, :delivery_id_eq).blank?
  } do
    side_panel t(".total") do
      basket_contents = collection.offset(nil).limit(nil).to_a
      totals = basket_contents_totals(basket_contents)
      unit = basket_contents.first&.unit ||
        BasketContent::Product.find_by(id: params.dig(:q, :product_id_eq))&.unit

      div number_line(
        BasketContent.human_attribute_name(:basket_quantity),
        display_basket_contents_total_quantity(totals[:quantity], unit),
        bold: true)
      div number_line(
        BasketContent.human_attribute_name(:price),
        cur(totals[:price]),
        bold: false)
    end
  end

  sidebar :member_visibility, only: :index, if: -> {
    index_delivery&.coming?
  } do
    t_scope = "active_admin.basket_contents.member_visibility"
    delivery = index_delivery

    settings_action = if authorized?(:update, Organization)
      link_to edit_organization_path(:basket_content), title: t("#{t_scope}.settings") do
        icon "sliders-horizontal", class: "icon-5"
      end
    end

    if Current.org.basket_content_member_visible?
      side_panel t(".member_visibility"), action: settings_action do
        if Current.org.basket_content_visible_for_delivery?(delivery)
          para t("#{t_scope}.currently_visible")
        else
          visible_at = Current.org.basket_content_member_visible_at(delivery)
          para t("#{t_scope}.visible_on_html", datetime: I18n.l(visible_at, format: :short))
        end
      end
    else
      side_panel t(".member_visibility"), action: settings_action do
        para t("#{t_scope}.disabled"), class: "text-sm is-muted"
      end
    end
  end

  sidebar :duplicate_all_to, only: :index, if: -> {
    authorized?(:create, BasketContent)
      && index_delivery
      && collection.present?
      && coming_deliveries_missing_contents.any?
  } do
    side_panel t(".duplicate_all_to") do
      render partial: "active_admin/basket_contents/duplicate_all_to",
        locals: { from_delivery: index_delivery, deliveries: coming_deliveries_missing_contents }
    end
  end

  sidebar :duplicate_all_from, only: :index, if: -> {
    authorized?(:create, BasketContent)
      && index_delivery
      && filled_deliveries_with_contents_missing.any?
  } do
    side_panel t(".duplicate_all_from") do
      render partial: "active_admin/basket_contents/duplicate_all_from",
        locals: { to_delivery: index_delivery, deliveries: filled_deliveries_with_contents_missing }
    end
  end

  sidebar_handbook_link("basket_content")

  collection_action :duplicate_all, method: :post do
    authorize!(:create, BasketContent)
    from = params.require(:from_delivery_id)
    to = params.require(:to_delivery_id)
    BasketContent.duplicate_all(from, to)
    redirect_to basket_contents_path(q: { delivery_id_eq: to })
  end

  member_action :inline_update, method: :patch do
    basket_content = BasketContent.find(params[:id])
    authorize!(:update, basket_content)
    basket_size_id = params.require(:basket_size_id)

    # Build the full quantities hash preserving existing values
    quantities = basket_content.basket_size_ids.each_with_object({}) do |id, h|
      h[id.to_s] = basket_content.basket_size_ids_quantity(id).to_s
    end
    quantities[basket_size_id.to_s] = params[:quantity].to_i

    basket_content.basket_size_ids_quantities = quantities
    basket_content.save!

    redirect_back fallback_location: collection_path(q: { delivery_id_eq: basket_content.delivery_id })
  end

  form data: {
    controller: "basket-content-form",
    action: [
      "input->basket-content-form#formChanged",
      "change->basket-content-form#formChanged"
    ].join(" "),
    "basket-content-form-target" => "form"
  } do |f|
    f.object.apply_form_params!(params)
    render partial: "active_admin/basket_contents/form", locals: { f: f, context: self }
  end

  permit_params(*%i[delivery_id product_id unit_price],
    depot_ids: [],
    basket_size_ids_quantities: {})

  before_build do |basket_content|
    basket_content.delivery_id ||= smart_referer(:delivery_id) || Delivery.next&.id
    if params[:action] == "new" && basket_content.depots.empty?
      basket_content.depots = Depot.kept
    end
  end

  before_action only: :index do
    params[:q] ||= {}
    # A request with no delivery stays that way: the index and the CSV are the fiscal year.
    if delivery_id = params.dig(:q, :delivery_id_eq)
      if delivery = Delivery.find_by(id: delivery_id)
        cweek = params.dig(:q, :cweek).presence
        fy_year = params.dig(:q, :during_year)
        if cweek && delivery.date.cweek != cweek.to_i
          params[:q].delete(:delivery_id_eq)
        elsif fy_year && fy_year.to_i != delivery.fy_year
          params[:q][:delivery_id_eq] = BasketContent.closest_delivery(fy_year)&.id
        else
          params[:q][:during_year] = delivery.fy_year
        end
      end
    end
  end

  controller do
    include TranslatedCSVFilename
    include ApplicationHelper
    include UncachedSendData

    helper_method :initial_distribution_data,
      :index_delivery,
      :index_delivery_producer_prices,
      :coming_deliveries_missing_contents,
      :filled_deliveries_with_contents_missing

    def index
      super do |format|
        format.xlsx do
          xlsx = XLSX::BasketContent.new(index_delivery)
          send_data xlsx.data,
            content_type: xlsx.content_type,
            filename: xlsx.filename
        end
      end
    end

    def create
      create! do |success, failure|
        success.html { redirect_to collection_path(q: { delivery_id_eq: resource.delivery_id }) }
      end
    end

    def update
      update! do |success, failure|
        success.html { redirect_to collection_path(q: { delivery_id_eq: resource.delivery_id }) }
      end
    end

    def scoped_collection
      super.joins(:delivery, :product)
    end

    # CSV streams in id batches. The index includes depots, and with
    # joins(:delivery, :product) that becomes one wide eager load, a row
    # per depot link. Drop those includes and preload what each row reads.
    def in_paginated_batches(&block)
      collection.except(:includes, :eager_load).reorder(:id).find_in_batches(batch_size: 1000) do |batch|
        ActiveRecord::Associations::Preloader.new(
          records: batch,
          associations: [ :delivery, { product: :producer }, :depots ]
        ).call
        BasketContent.assign_baskets_counts!(batch)
        batch.each { |resource| yield apply_decorator(resource) }
      end
    end

    private

    def initial_distribution_data(basket_content)
      distribution = basket_content.form_distribution_data(params)
      distribution[:depot_ids] ||= Depot.kept.pluck(:id)
      distribution[:depots] = Depot.kept.order_by_name
      distribution[:depot_groups] = helpers.admin_depots_grouped_collection
      distribution
    end

    def index_delivery
      return @index_delivery if defined?(@index_delivery)

      delivery_id = params.dig(:q, :delivery_id_eq)
      @index_delivery = delivery_id.present? ? Delivery.find_by(id: delivery_id) : nil
    end

    def index_delivery_producer_prices
      return @index_delivery_producer_prices if defined?(@index_delivery_producer_prices)

      @index_delivery_producer_prices = index_delivery&.basket_content_producer_prices || []
    end

    def coming_deliveries_missing_contents
      @coming_deliveries_missing_contents ||=
        if (delivery = index_delivery)
          BasketContent.coming_deliveries_missing_contents_from(delivery).to_a
        else
          []
        end
    end

    def filled_deliveries_with_contents_missing
      @filled_deliveries_with_contents_missing ||=
        if (delivery = index_delivery)
          BasketContent.filled_deliveries_with_contents_missing_from(delivery).to_a
        else
          []
        end
    end
  end

  order_by(:product_name) do |clause|
    BasketContent::Product
      .order_by_name(clause.order)
      .order_values
      .join(" ")
  end

  order_by(:delivery_date) do |clause|
    Delivery
      .reorder(date: clause.order)
      .order_values
      .map(&:to_sql)
      .join(" ")
  end

  config.sort_order = "product_name_asc"
end
