# frozen_string_literal: true

ActiveAdmin.register Shop::Order do
  menu \
   parent: :navshop,
   priority: 1,
   url: -> { smart_or_pending_shop_orders_path }

  breadcrumb do
    links = [ t("active_admin.menu.shop") ]

    if params[:action] == "new"
      links << link_to(Shop::Order.model_name.human(count: 2), smart_shop_orders_path)
    elsif params[:action] != "index"
      links << link_to(
        [ Shop::Order.model_name.human(count: 2), resource.delivery.display_name ].join(" – ").html_safe,
        shop_orders_path(q: { _delivery_gid_eq: resource.delivery_gid }))
      if params["action"] == "edit"
        links << auto_link(resource, resource.id)
      end
    end
    links
  end

  scope :all_without_cart, default: true
  scope :pending, group: :state
  scope :invoiced, group: :state

  filter :_delivery_gid,
    as: :select,
    collection: -> { shop_deliveries_collection(used: true) },
    label: -> { Delivery.model_name.human }
  filter :during_year,
    as: :select,
    collection: -> { fiscal_years_collection }
  filter :created_at
  filter :id, as: :numeric
  filter :member,
    as: :select,
    collection: -> { members_collection(collection) },
    input_html: -> { searchable_select_input_html }
  filter :depot, as: :select, collection: -> { admin_depots_collection }
  filter :amount

  includes :member, :depot,
    order_group: { invoice: { pdf_file_attachment: :blob } },
    invoice: { pdf_file_attachment: :blob }
  index download_links: [ :csv, :xlsx ], title: -> {
    title = Shop::Order.model_name.human(count: 2)
    if params.dig(:q, :_delivery_gid_eq).present?
        && delivery = GlobalID::Locator.locate(params.dig(:q, :_delivery_gid_eq))
      title += " – #{delivery.display_name}"
    end
    title
  } do
    selectable_column(class: "w-px") if params[:scope].in?([ nil, "pending" ])
    column :id, class: "col-secondary"
    column :created_at, ->(order) { l(order.date, format: :number) }, class: "text-right col-secondary"
    column :member, sortable: "members.name"
    if params.dig(:q, :_delivery_gid_eq).present?
      column :depot, sortable: "depots.name", class: "col-secondary"
    else
      column :delivery, ->(order) { auto_link order.delivery, order.delivery.display_name  }, sortable: "delivery_id", class: "col-secondary"
    end
    column :amount, ->(order) { cur(order.amount, unit: false) }, class: "text-right tabular-nums"
    column :state, class: "text-right" do |order|
      if order.group_invoice? && order.pending?
        tooltip("shop-order-#{order.id}-period", group_invoice_waiting_tooltip(order)) do
          content_tag(:span, "#{order.group_invoice_status_name}*",
            class: "status-tag", data: { status: order.state })
        end
      else
        aligned_status_tag(order.state, label: order.state_i18n_name)
      end
    end
    actions class: "col-secondary" do |order|
      text_node link_to(new_shop_order_path(shop_order_id: order.id), title: t(".duplicate")) {
        icon "copy", class: "icon-5"
      }
      text_node link_to_invoice_pdf(order.invoice)
    end
  end

  csv do
    column :id
    column(:member_id) { |o| o.member&.display_id }
    column(:name) { |o| o.member.name }
    column(:emails) { |o| o.member.emails_array.join(", ") }
    column(:delivery) { |o| o.delivery.to_label }
    column(:delivery_date) { |o| o.delivery.date }
    column(:depot) { |o| o.depot&.name }
    column :created_at
    column :state, &:state_i18n_name
    column :amount
    column(:invoice_id) { |o| o.invoice&.id }
    column(:paid_amount) { |o| o.invoice&.paid_amount }
    column(:balance) { |o| o.invoice&.balance }
  end

  sidebar_shop_admin_only_warning
  sidebar_shop_no_open_delivery_warning

  sidebar :total, only: :index do
    side_panel t(".total") do
      totals = Shop::Order.effective_invoice_totals(collection)
      if params[:scope].in? [ "invoiced", nil ]
        div number_line(t("billing.scope.paid"), cur(totals[:paid], unit: false), bold: false)
        div number_line(t("billing.scope.missing"), cur(totals[:missing], unit: false), bold: false)
        div number_line(t(".amount"), cur(totals[:amount]), border_top: true)
      else
        div number_line(t(".amount"), cur(totals[:amount]))
      end
    end
  end

  sidebar :shop_status, if: -> { params.dig(:q, :_delivery_gid_eq).present? }, only: :index do
    side_panel t(".shop_status") do
      delivery = GlobalID::Locator.locate(params[:q][:_delivery_gid_eq])
      if delivery == Delivery.shop_open.next
        if delivery.shop_open?
          span t("active_admin.shared.sidebar_section.shop_open_until_html", date: l(delivery.date, format: :long), end_date: l(delivery.shop_closing_at, format: :medium))
        else
          span t("active_admin.shared.sidebar_section.shop_closed_html", date: l(delivery.date, format: :long))
        end
      elsif delivery.date.past?
        span t("active_admin.shared.sidebar_section.shop_closed_html", date: l(delivery.date, format: :long))
      else
        span t("active_admin.shared.sidebar_section.shop_not_open_yet_html", date: l(delivery.date, format: :long))
      end
    end
  end

  sidebar :billing, if: -> { params.dig(:q, :_delivery_gid_eq).present? }, only: :index do
    side_panel t(".billing"), action: handbook_icon_link("shop", anchor: Current.org.shop_invoice_period? ? "group-invoicing" : "billing") do
      if period = Current.org.shop_invoice_period
        span t("shop.orders_grouped_invoicing", period: t("shop.group_invoice.periods.#{period}"))
      elsif delay = Current.org.shop_order_automatic_invoicing_delay_in_days
        delivery = GlobalID::Locator.locate(params[:q][:_delivery_gid_eq])
        date = delivery.date + delay.days
        span t("shop.orders_automatic_invoicing", date: l(date, format: :long))
      else
        span t("shop.orders_manual_invoicing")
      end
    end
  end

  sidebar_handbook_link("shop#orders")

  show do |order|
    if order.group_invoice? && order.pending?
      info_pane do
        span class: "cluster is-spread" do
          span { group_invoice_info_html(order) }
          if authorized?(:invoice_period, order) && Current.org.iban?
            text_node invoice_period_button(order)
          end
        end
      end
    end
    columns do
      column do
        panel Shop::Product.model_name.human(count: 2), icon: "shopping-basket", count: order.items.size do
          table_for order.items.includes(:product, :product_variant), class: "table-auto" do
            column(:product) { |i|
              auto_link i.product,
                "#{i.product.name}, #{i.product_variant.name}",
                data: { "table-row-action": "edit" }
            }
            column(Shop::OrderItem.human_attribute_name(:price), class: "text-right") { |i|
              shop_unit_amount(i.item_price, i.product_variant.unit)
            }
            column(:quantity, class: "text-right") { |i|
              shop_unit_quantity(i.quantity, i.product_variant.unit)
            }
            column(:amount, class: "text-right") { |i| cur(i.amount) }
          end
        end
      end
      column do
        panel t(".details"), icon: "notebook-text" do
          attributes_table do
            row :id
            row(:member)
            row(:delivery) { auto_link order.delivery, order.delivery.display_name }
            row(:depot)
            row(:weight) { shop_weight(order.weight_in_kg) }
            row(:created_at) { l(order.created_at, format: :medium) }
            row(:updated_at) { l(order.updated_at, format: :medium) }
          end
        end

        panel t("billing.title"), icon: "banknotes", data: ({ controller: "auto-refresh" } if order.invoice&.processing?) do
          attributes_table do
            if order.amount_percentage?
              row(:amount_before_percentage) { cur(order.amount_before_percentage) }
              row(:amount_percentage) { number_to_percentage(order.amount_percentage, precision: 1) }
            end
            row(:amount) { cur(order.amount) }
            if order.invoice
              row(:invoice) { auto_link order.invoice, order.invoice.id }
              row(:state) { aligned_status_tag(order.invoice.state, label: order.invoice.state_i18n_name) }
              row(:paid_amount) { ccur(order.invoice, :paid_amount) }
              row(:balance) { ccur(order.invoice, :balance) }
            end
          end
        end

        render "active_admin/attachments/panel", attachments: order.attachments


        active_admin_comments_for(order)
      end
    end
  end

  form do |f|
    f.semantic_errors :base
    f.semantic_errors :amount

    f.inputs t(".details"), icon: "notebook-text" do
      f.input :member,
        collection: members_collection(featured: Shop::Order.all_without_cart),
        prompt: true,
        input_html: searchable_select_input_html
      f.input :delivery_gid,
        label: Delivery.model_name.human,
        prompt: true,
        collection: shop_deliveries_collection
      unless f.object.new_record?
        f.input :depot,
          prompt: true,
          collection: admin_depots_collection
      end
      f.input :amount_percentage,
        step: 0.1, min: -100, max: 200,
        hint: I18n.t("formtastic.hints.shop/order.amount_percentage")
      f.has_many :items, allow_destroy: true, data: {
        controller: "form-reset",
        "form-reset-quantity-labels-value" => {
          kg: Shop::OrderItem.human_attribute_name("quantity/kg"),
          pc: Shop::OrderItem.human_attribute_name("quantity/pc")
        }.to_json,
        "form-reset-price-suffixes-value" => {
          kg: "/#{t("units.kg.flex")}",
          pc: "/#{t("units.pc.flex")}"
        }.to_json
      } do |ff|
        ff.input :product_variant,
          label: t("active_admin.searchable_select.product_and_variant"),
          collection: shop_order_variants_collection(ff.object.product_variant),
          prompt: true,
          input_html: searchable_select_input_html(
            data: {
              action: "form-reset#reset",
              searchable_select_placeholder_value: t("active_admin.searchable_select.products_placeholder"),
              searchable_select_empty_value: t("active_admin.searchable_select.products_no_results")
            }
          )
        ff.input :quantity,
          as: :number,
          label: Shop::OrderItem.human_attribute_name(ff.object.product_variant&.kg? ? "quantity/kg" : "quantity/pc"),
          step: ff.object.product_variant&.kg? ? 0.01 : 1,
          min: ff.object.product_variant&.kg? ? 0.01 : 1,
          label_html: { data: { "form-reset-target" => "quantityLabel" } },
          input_html: {
            value: helpers.shop_quantity(ff.object.quantity),
            data: { form_reset_target: "quantity" }
          }
        price_html = catalog_price_input_html(ff.object.item_price, ff.object.product_variant&.price)
        unit = ff.object.product_variant&.unit || "pc"
        ff.template.concat(ff.template.tag.li(class: "input numeric stringish") {
          ff.template.safe_join([
            ff.label(:item_price, Shop::OrderItem.human_attribute_name(:price)),
            ff.template.tag.div(class: "cluster") {
              ff.template.safe_join([
                ff.text_field(:item_price, type: "number", step: 0.01, min: 0, **price_html),
                ff.template.tag.span(
                  "/#{t("units.#{unit}.flex")}",
                  class: "text-sm is-muted",
                  data: { form_reset_target: "priceSuffix" })
              ])
            },
            ff.template.tag.p(t("formtastic.hints.shop/order_item.item_price"), class: "inline-hints")
          ])
        })
      end
      f.semantic_errors :items
    end

    f.inputs Attachment.model_name.human(count: 2), icon: "paperclip" do
      f.para t(".invoice_attachments_html")
      render partial: "active_admin/attachments/form", locals: { f: f }
    end

    f.actions do
      f.action :submit
      cancel_link shop_orders_path(q: { _delivery_gid_eq: f.object.delivery_gid })
    end
  end

  permit_params(
    :member_id,
    :delivery_gid,
    :depot_id,
    :amount_percentage,
    attachments_attributes: [ :id, :file, :_destroy ],
    items_attributes: [
      :id,
      :product_id,
      :product_variant_id,
      :item_price,
      :quantity,
      :_destroy
    ])

  action_item :duplicate, only: :show, if: -> { authorized?(:create, resource) } do
    action_link t(".duplicate"), new_shop_order_path(shop_order_id: resource.id),
      icon: "copy"
  end

  action_item :cancel, only: :show, if: -> { authorized?(:cancel, resource) } do
    action_button t(".cancel_action"), cancel_shop_order_path(resource),
      data: { confirm: t(".cancel_action_confirm") },
      icon: "square-pen"
  end

  member_action :cancel, method: :post, only: :show, if: -> { resource.can_cancel? } do
    resource.admin = current_admin
    resource.cancel!
    redirect_to edit_shop_order_path(resource), notice: t(".flash.notice")
  end

  action_item :new_payment, only: :show, if: -> { authorized?(:create, Payment) && resource.invoice } do
    action_link t(".new_payment"), new_payment_path(
      invoice_id: resource.invoice.id, amount: [ resource.invoice.amount, resource.invoice.missing_amount ].min),
      icon: "plus"
  end

  action_item :delivery_pdf, only: :show do
    action_link t(".delivery_order"), delivery_shop_orders_path(delivery_gid: resource.delivery_gid, shop_order_id: resource.id, format: :pdf),
      target: "_blank",
      icon: "file-down"
  end

  action_item :pdf, only: :show, if: -> { resource.invoice&.processed? } do
    action_link Invoice.model_name.human, pdf_invoice_path(resource.invoice),
      target: "_blank",
      icon: "file-down"
  end

  action_item :invoice, only: :show, if: -> { authorized?(:invoice, resource) && Current.org.iban? } do
    action_button t(".invoice_action"), invoice_shop_order_path(resource),
      icon: "banknotes"
  end

  action_item :invoice_disabled, only: :show, if: -> { authorized?(:invoice, resource) && !Current.org.iban? } do
    action_button t(".invoice_action"),
      disabled: true,
      disabled_tooltip: t(".invoice_disabled_reason", iban_type: Current.org.iban_type_name),
      icon: "banknotes"
  end

  member_action :invoice, method: :post, only: :show, if: -> { resource.can_invoice? } do
    resource.admin = current_admin
    resource.invoice!
    redirect_to resource_path, notice: t(".flash.notice")
  end

  member_action :invoice_period, method: :post do
    authorize! :invoice_period, resource
    orders = period_orders_for(resource)
    group = Shop::OrderGroup.invoice_orders!(orders)
    invoice = group&.reload&.invoice
    if invoice
      redirect_to invoice, notice: t("shop.group_invoice.created")
    else
      redirect_back fallback_location: resource_path, alert: t("shop.group_invoice.nothing_pending")
    end
  end

  action_item :delivery_pdf, only: :index do
    delivery_gid = params.dig(:q, :_delivery_gid_eq)
    if delivery_gid.present?
      depot_id = params.dig(:q, :depot_id_eq)
      action_link t(".delivery_orders"), delivery_shop_orders_path(delivery_gid: delivery_gid, depot_id: depot_id, format: :pdf),
        icon: "file-down",
        target: "_blank"
    else
      action_button t(".delivery_orders"),
        disabled: true,
        disabled_tooltip: t(".delivery_orders_filter_required"),
        icon: "file-down"
    end
  end

  action_item :order_items_xlsx, only: :index do
    permitted_params = params.permit(:scope, q: {}).to_h
    action_link "XLSX", shop_orders_path(**permitted_params, format: :xlsx),
      icon: "file-down",
      target: "_blank"
  end

  batch_action :invoice, if: ->(_attr) {
    authorized?(:batch_action, Shop::Order) && Current.org.iban? && params[:scope].in?([ nil, "pending" ])
  }, confirm: true do |selection|
    authorize! :batch_action, Shop::Order
    raise ActiveAdmin::AccessDenied.new(current_admin, :batch_action, Shop::Order) unless Current.org.iban?
    orders = Shop::Order.where(id: selection).includes(:member, :delivery, items: [ :product, :product_variant ])
    orders.group_by { |order| order.group_invoice? ? [ order.member_id, order.invoice_period_key ] : order.id }.each_value do |group|
      if group.first.group_invoice?
        Shop::OrderGroup.invoice_orders!(group.select(&:pending?))
      else
        group.each do |order|
          order.admin = current_admin
          order.invoice! if order.can_invoice?
        end
      end
    end
    redirect_back fallback_location: collection_path
  end

  collection_action :delivery, method: :get, if: -> { params[:delivery_gid].present? } do
    authorize! :delivery, Shop::Order
    delivery = GlobalID::Locator.locate(params[:delivery_gid])
    raise ActiveRecord::RecordNotFound unless delivery

    depot = Depot.find(params[:depot_id]) if params[:depot_id].present?
    order = Shop::Order.find(params[:shop_order_id]) if params[:shop_order_id].present?
    pdf = PDF::Shop::Delivery.new(delivery, order: order, depot: depot)
    send_data pdf.render,
      content_type: pdf.content_type,
      filename: pdf.filename,
      disposition: "inline"
  end
  before_action only: :index do
    if params.dig(:q, :during_year).present? && params.dig(:q, :during_year).to_i != Current.fy_year && params[:scope].nil?
      redirect_to url_for(params.to_unsafe_h.merge(scope: :all))
    end
  end

  before_update do |order|
    order.admin = current_admin
  end

  controller do
    include TranslatedCSVFilename
    include ApplicationHelper
    include ShopHelper
    include UncachedSendData

    before_build do |order|
      if source = Shop::Order.includes(items: [ :product, :product_variant ]).find_by(id: params[:shop_order_id])
        copy_shop_order(order, source)
      else
        order.member_id ||= smart_referer(:member_id)
        order.delivery_gid ||= smart_referer(:_delivery_gid)
        order.delivery ||= Delivery.next
      end
      order.admin = current_admin
    end

    before_create do |order|
      cart_order = Shop::Order.cart.find_by(member_id: order.member_id, delivery_id: order.delivery_id)
      if cart_order && (!cart_order.can_member_update? || cart_order.empty?)
        cart_order.destroy
      end
    end

    after_create do |order|
      order.confirm! if order.valid?
    end

    def find_resource
      scoped_collection
        .where(id: params[:id])
        .includes(:order_group, items: [ :product, :product_variant ])
        .first!
    end

    def apply_sorting(chain)
      super(chain).joins(:member).merge(Member.order_by_name)
    end

    def apply_pagination(chain)
      return chain if params["format"] == "xlsx"

      super
    end

    def index
      super do |format|
        format.xlsx do
          xlsx = XLSX::Shop::OrderItem.new(collection)
          send_data xlsx.data,
            content_type: xlsx.content_type,
            filename: xlsx.filename
        end
      end
    end

    private

    def copy_shop_order(order, source)
      order.member = source.member
      order.amount_percentage = source.amount_percentage
      order.delivery = delivery_for_duplicate(source)
      source.items.each do |item|
        next unless item.product&.kept? && item.product_variant&.kept?

        copy = order.items.build(quantity: item.quantity)
        copy.product_variant_id = item.product_variant_id
        copy.item_price = item.item_price
      end
    end

    def delivery_for_duplicate(order)
      current = Delivery.shop_open.next
      return current if current && current != order.delivery

      next_shop_delivery_after(current || order.delivery)
    end

    def next_shop_delivery_after(delivery)
      return unless delivery

      Delivery.shop_open.coming.where("date > ?", delivery.date).first
    end
  end

  order_by("members.name") do |clause|
    Member
      .order_by_name(clause.order)
      .order_values
      .join(" ")
  end

  order_by("depots.name") do |clause|
    Depot
      .reorder_by_name(clause.order)
      .order_values
      .join(" ")
  end

  config.sort_order = "created_at_desc"
  config.batch_actions = true
end
