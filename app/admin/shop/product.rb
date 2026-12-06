# frozen_string_literal: true

ActiveAdmin.register Shop::Product do
  menu parent: :navshop, priority: 2
  actions :all, except: [ :show ]

  breadcrumb do
    if params["action"] == "index"
      [ t("active_admin.menu.shop") ]
    else
      links = [
        t("active_admin.menu.shop"),
        link_to(Shop::Product.model_name.human(count: 2), shop_products_path)
      ]
      if params["action"].in? %W[edit]
        links << resource.name
      end
      links
    end
  end

  scope :all
  scope :available, group: :availability, default: true
  scope :unavailable, group: :availability

  filter :name_cont,
    label: -> { Shop::Product.human_attribute_name(:name) },
    as: :string
  filter :tags, as: :select, collection: -> { Shop::Tag.kept }
  filter :producer, as: :select, collection: -> { Producer.kept }
  filter :depot, as: :select, collection: -> { admin_depots_collection }
  filter :delivery, as: :select, collection: -> { Delivery.coming.shop_open }
  filter :variant_name_cont,
    label: -> { Shop::ProductVariant.model_name.human(count: 1) },
    as: :string
  filter :price,
    label: -> { Shop::ProductVariant.human_attribute_name(:price) },
    as: :numeric
  filter :stock,
    label: -> { Shop::ProductVariant.human_attribute_name(:stock_filter) },
    as: :numeric

  includes :uninvoiced_orders, :order_items, variants: :basket_complement
  index do
    selectable_column(class: "w-px")
    column :name, ->(product) { auto_link product }, sortable: true
    column Shop::ProductVariant.model_name.human(count: 2), ->(product) {
      display_variants(self, product)
    }, class: "col-variants"
    actions
  end

  action_item :tags, only: :index do
    action_link Shop::Tag.model_name.human(count: 2), shop_tags_path, icon: "tag"
  end

  action_item :producers, only: :index do
    action_link Producer.model_name.human(count: 2), producers_path, icon: "user-round-group"
  end

  csv do
    column(:id)
    column(:producer) { |p| p.producer&.name }
    column(:name)
    column(:basket_complement) { |p|
      p.variants.find { |variant| variant.id == p["variant_id"] }&.basket_complement&.name
    }
    column(:product_variant)  { |p| p[:variant_name] }
    column(:price) { |p| p["variant_price"] }
    column(:weight_in_kg) { |p| p["variant_weight_in_kg"] }
    column(:unit) { |p| p["variant_unit"] }
    column(Shop::ProductVariant.human_attribute_name(:stock_filter)) { |p| shop_quantity(p["variant_stock"]) }
    column(:available)
  end

  sidebar_shop_admin_only_warning
  sidebar_shop_no_open_delivery_warning
  sidebar_handbook_link("shop#products")

  form do |f|
    f.semantic_errors :base

    f.inputs t(".details"), icon: "notebook-text" do
      translated_input(f, :names)
      translated_input(f, :descriptions, as: :action_text)
      f.input :tags,
        as: :check_boxes,
        collection: Shop::Tag.kept.order_by_name,
        toggle_all: false
      f.input :producer, collection: Producer.kept
      f.input :display_in_delivery_sheets,
        as: :boolean,
        input_html: { disabled: f.object.linked_to_basket_complement? },
        hint: t("formtastic.hints.shop/product.display_in_delivery_sheets")
    end
    f.inputs Shop::ProductVariant.model_name.human(count: 2), icon: "list-tree" do
      basket_complements = BasketComplement.includes(:shop_product_variant).ordered
      f.has_many :variants, allow_destroy: ->(pv) { pv.can_destroy? }, heading: nil,
        data: {
          controller: "price-unit-suffix",
          "price-unit-suffix-suffixes-value" => { kg: "/#{t("units.kg.flex")}", pc: "/#{t("units.pc.flex")}" }.to_json,
          "price-unit-suffix-stock-labels-value" => {
            kg: Shop::ProductVariant.human_attribute_name("stock/kg"),
            pc: Shop::ProductVariant.human_attribute_name(:stock)
          }.to_json
        } do |ff|
        translated_input(ff, :names)
        ff.input :unit,
          as: :select,
          collection: units_collection,
          include_blank: false,
          required: false,
          hint: (t("formtastic.hints.shop/product_variant.unit") unless ff.object.can_delete?),
          input_html: {
            disabled: !ff.object.can_delete?,
            data: {
              "price-unit-suffix-target" => "select",
              action: "price-unit-suffix#update"
            }
          }
        ff.template.concat(ff.template.tag.li(class: "input number") {
          ff.template.safe_join([
            ff.label(:price),
            ff.template.tag.div(class: "cluster") {
              ff.template.safe_join([
                ff.text_field(:price, type: "number", step: 0.01, min: 0, max: 99999.99, required: true),
                ff.template.tag.span(
                  "/#{t("units.#{ff.object.unit || "pc"}.flex")}",
                  class: "text-sm is-muted",
                  data: { price_unit_suffix_target: "text" })
              ])
            }
          ])
        })
        ff.input :weight_in_kg,
          as: :number, step: 0.001, min: 0, required: false,
          wrapper_html: {
            class: ("hidden" if ff.object.kg?),
            data: { "price-unit-suffix-target" => "weight" }
          }
        ff.input :stock,
          as: :number,
          label: ff.object.kg? ? Shop::ProductVariant.human_attribute_name("stock/kg") : Shop::ProductVariant.human_attribute_name(:stock),
          step: ff.object.kg? ? 0.01 : 1,
          min: 0,
          required: false,
          label_html: { data: { "price-unit-suffix-target" => "stockLabel" } },
          input_html: {
            value: helpers.shop_quantity(ff.object.stock),
            data: { "price-unit-suffix-target" => "stock" }
          }
        ff.input :basket_complement,
          collection: basket_complements.map { |bc|
            linked_variant = bc.shop_product_variant
            [ bc.name, bc.id, disabled: linked_variant && linked_variant != ff.object ]
          },
          wrapper_html: {
            class: ("hidden" if ff.object.kg? && ff.object.basket_complement_id.blank?),
            data: { "price-unit-suffix-target" => "complement" }
          }
        ff.input :available, as: :boolean, required: false
      end
      f.semantic_errors :variants
    end
    f.inputs t(".availability"), icon: "eye" do
      div "data-controller" => "form-checkbox-toggler" do
        f.input :available,
          as: :boolean,
          required: false,
          input_html: { data: {
            form_checkbox_toggler_target: "checkbox",
            action: "form-checkbox-toggler#toggleInput"
          } }
        f.input :available_for_depot_ids,
          label: Depot.model_name.human(count: 2),
          as: :check_boxes,
          for: Depot,
          collection: admin_depots,
          input_html: {
            data: { form_checkbox_toggler_target: "input" }
          }
        coming_deliveries = Delivery.coming.shop_open.all
        if coming_deliveries.any?
          f.input :available_for_delivery_ids,
            label: Delivery.model_name.human(count: 2),
            as: :check_boxes,
            for: Delivery,
            collection: coming_deliveries,
            input_html: {
              data: { form_checkbox_toggler_target: "input" }
            }
        end
      end
    end

    f.actions
  end

  permit_params(
    :producer_id,
    :available,
    :display_in_delivery_sheets,
    *I18n.available_locales.map { |l| "name_#{l}" },
    *I18n.available_locales.map { |l| "description_#{l}" },
    tag_ids: [],
    available_for_depot_ids: [],
    available_for_delivery_ids: [],
    variants_attributes: [
      :id,
      :basket_complement_id,
      :price,
      :unit,
      :weight_in_kg,
      :stock,
      :available,
      :_destroy,
      *I18n.available_locales.map { |l| "name_#{l}" }
    ])

  before_build do |product|
    if params[:action] == "new"
      product.available ||= true
      product.variants << Shop::ProductVariant.new if product.variants.none?
    end
  end

  batch_action :make_available, if: ->(_attr) {
    authorized?(:batch_action, Shop::Product) && params[:scope] == "unavailable"
  } do |selection|
    authorize! :batch_action, Shop::Product
    Shop::Product.kept.where(id: selection).update_all(available: true)
    redirect_back fallback_location: collection_path
  end

  batch_action :make_unavailable, if: ->(_attr) {
    authorized?(:batch_action, Shop::Product) && (!params[:scope] || params[:scope] == "available")
  } do |selection|
    authorize! :batch_action, Shop::Product
    Shop::Product.kept.where(id: selection).update_all(available: false)
    redirect_back fallback_location: collection_path
  end

  controller do
    include TranslatedCSVFilename
    include ShopHelper

    def find_collection(options = {})
      collection = super
      if params[:format] == "csv"
        collection = collection.left_joins(:variants).select(<<-SQL)
          shop_products.*,
          shop_product_variants.id as variant_id,
          json_extract(shop_product_variants.names, '$.#{I18n.locale}') as variant_name,
          shop_product_variants.price as variant_price,
          shop_product_variants.weight_in_kg as variant_weight_in_kg,
          shop_product_variants.unit as variant_unit,
          shop_product_variants.stock as variant_stock
        SQL
      end
      collection
    end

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

  config.batch_actions = true
  config.sort_order = "name_asc"
end
