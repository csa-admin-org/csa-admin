# frozen_string_literal: true

ActiveAdmin.register Delivery do
  menu parent: :other, priority: 10

  scope :all
  scope :coming, group: :period, default: true
  scope :past, group: :period

  filter :during_year,
    as: :select,
    collection: -> { fiscal_years_collection }
  filter :date
  filter :cweek,
    as: :select,
    label: -> { Delivery.human_attribute_name(:cweek) },
    collection: -> { cweeks_collection }
  filter :wday, as: :select, collection: -> { wdays_collection }
  filter :month, as: :select, collection: -> { months_collection }
  filter :basket_complements,
    as: :select,
    collection: -> { admin_basket_complements_collection },
    if: :any_basket_complements?
  filter :shop_open,
    label: -> { t("shop.title") },
    as: :boolean,
    if: ->(proc) { feature?("shop") }
  filter :note, as: :string

  includes :basket_complements, :basket_complements_deliveries

  # Workaround for ActionController::UnknownFormat (xlsx download)
  # https://github.com/activeadmin/activeadmin/issues/4945#issuecomment-302729459
  index download_links: -> { params[:action] == "show" ? [ :xlsx, :pdf ] : [ :csv ] }, class: "table-auto" do
    if delivery_batch_actions_available?
      column resource_selection_toggle_cell, class: "col-selectable w-px", sortable: false do |delivery|
        if delivery_selectable?(delivery)
          data = delivery_batch_destroyable?(delivery) ? {} : { batch_actions_disabled: "destroy" }
          resource_selection_cell(delivery, data: data)
        end
      end
    end
    has_complements = BasketComplement.kept.any?
    has_shop = feature?("shop")
    column "#", ->(delivery) { delivery_number_tag(delivery) }, class: "w-px text-right col-secondary"
    column t("delivery.cweek_label"), ->(delivery) { delivery_cweek_tag(delivery) }, class: "w-px text-right col-secondary"
    column :date, ->(delivery) { l(delivery.date, format: :medium).upcase_first }, class: "w-px text-right is-nowrap"
    if has_complements
      column(:basket_complements, class: "col-secondary") { |d| d.basket_complements.map(&:name).to_sentence }
    end
    if has_shop
      column :shop, ->(delivery) {
        aligned_status_tag(delivery.shop_configured_open?)
      }, class: [ "text-right", ("w-px" if has_complements) ].compact.join(" ")
    end
    actions class: [ ("w-px" if has_complements || has_shop), "col-secondary" ].compact.join(" ") do |delivery|
      icon_file_links(
        icon_file_link(:csv, baskets_path(q: { delivery_id_eq: delivery.id }, format: :csv), size: 5, title: Delivery.human_attribute_name(:summary)),
        icon_file_link(:xlsx, delivery_path(delivery, format: :xlsx), size: 5, title: Delivery.human_attribute_name(:summary)),
        icon_file_link(:pdf, delivery_path(delivery, format: :pdf), size: 5, title: Delivery.human_attribute_name(:sheets), target: "_blank"))
    end
  end

  csv do
    counts = {}
    export_collection = collection.except(:limit, :offset)
    delivery_ids = export_collection.select(:id)
    fiscal_years =
      if params.dig(:q, :during_year).present?
        [ Current.org.fiscal_year_for(params.dig(:q, :during_year)) ]
      else
        dates = export_collection.reorder(nil).distinct.pluck("deliveries.date")
        if dates.empty?
          dates = [ params.dig(:q, :date_eq), params.dig(:q, :date_gteq), params.dig(:q, :date_lteq) ].filter_map do |d|
            Date.parse(d.to_s) if d.present?
          rescue Date::Error
            nil
          end
        end
        dates.map { |date| Current.org.fiscal_year_for(date) }.uniq
      end
    complement_counts = BasketComplementCount.counts_by_delivery(delivery_ids)
    complements = BasketComplementCount.used_in_fiscal_years(fiscal_years).to_a

    column(:id)
    column(:fiscal_year)
    column(:date)
    column(:number)
    column(:baskets) { |d| (counts[d.id] ||= d.basket_counts).all.sum(&:count) }
    BasketSize.for(
      Basket.deliverable.where(delivery_id: delivery_ids)
    ).each do |basket_size|
      column(basket_size.name) { |d| (counts[d.id] ||= d.basket_counts).sum_basket_size(basket_size.id) }
    end
    column(:absent_baskets) { |d| d.basket_counts(scope: :absent).all.sum(&:count) }
    if BasketComplement.kept.any?
      column(:basket_complements) { |d|
        complements.select { |c| complement_counts[[ d.id, c.id ]].positive? }.map(&:name).to_sentence
      }
    end
    if feature?("shop")
      column("#{t("shop.title")}: #{Delivery.human_attribute_name(:shop_open)}") { |d| d.shop_configured_open? }
    end
    column(:basket_size_price_percentage)
    column(:note)
    complements.each do |complement|
      column(complement.name, humanize_name: false) { |d| complement_counts[[ d.id, complement.id ]] }
    end
  end

  action_item :delivery_cycle, only: :index do
    action_link DeliveryCycle.model_name.human(count: 2), delivery_cycles_path, icon: "calendar-cog"
  end

  action_item :baskets_csv, only: :index, if: -> { params.dig(:q, :during_year).present? } do
    action_link Basket.model_name.human(count: 2), baskets_path(q: { during_year: params.dig(:q, :during_year) }, format: :csv),
      target: "_blank",
      icon: "file-down"
  end

  sidebar_handbook_link("deliveries")

  show title: ->(d) { d.display_name(format: :long, capitalize: true) } do |delivery|
    columns do
      column do
        panel Basket.model_name.human(count: 2), icon: "shopping-bag", action: icon_file_links(
          icon_file_link(:csv, baskets_path(q: { delivery_id_eq: delivery.id }, format: :csv), title: Delivery.human_attribute_name(:summary)),
          icon_file_link(:xlsx, delivery_path(delivery, format: :xlsx), title: Delivery.human_attribute_name(:summary)),
          icon_file_link(:pdf, delivery_path(delivery, format: :pdf), title: Delivery.human_attribute_name(:sheets), target: "_blank")) do
          counts = delivery.basket_counts
          complement_counts = delivery.basket_complement_counts
          if counts.present? || complement_counts.present?
            render partial: "active_admin/deliveries/baskets",
              locals: {
                delivery: delivery,
                scope: :active,
                counts: counts,
                complement_counts: complement_counts
              }

            div do
              render partial: "active_admin/deliveries/absences", locals: { delivery: delivery }
              render partial: "active_admin/deliveries/changes", locals: { delivery: delivery }
            end
          else
            div(class: "missing-data") { t("active_admin.empty") }
          end
        end
      end

      column do
        panel t(".details"), icon: "notebook-text" do
          attributes_table do
            row("#") { delivery_number_tag(delivery) }
            row(:cweek) { delivery_cweek_tag(delivery) }
            row(:note) { text_format(delivery.note) }
          end
        end

        panel Delivery.human_attribute_name(:sheets_pdf), icon: "file-spreadsheet" do
          attributes_table do
            row(Announcement.model_name.human(count: 2)) {
              count = Announcement.active.deliveries_eq(delivery.id).count
              link_to t("announcements.active", count: count), announcements_path(scope: :active, q: { deliveries_eq: delivery.id })
            }
          end
        end

        if delivery.basket_size_price_percentage?
          panel t(".billing"), icon: "banknotes" do
            attributes_table do
              row(:basket_size_price) { number_to_percentage(delivery.basket_size_price_percentage || 100, precision: 0) }
            end
          end
        end

        if feature?("shop")
          panel t("shop.title"), icon: "shopping-basket" do
            attributes_table do
              row(t("shop.open")) { aligned_status_tag(delivery.shop_open?) }
              if delivery.shop_open
                row(:depots) { display_depots(delivery.shop_open_for_depots) }
              end
              row(Shop::Order.model_name.human(count: 2)) {
                orders_count = delivery.shop_orders.all_without_cart.count
                if orders_count.positive?
                  link_to(orders_count, shop_orders_path(q: { _delivery_gid_eq: delivery.gid }, scope: :all_without_cart))
                else
                  content_tag :span, t("active_admin.empty"), class: "muted-data"
                end
              }
            end
          end
        end

        if feature?("basket_content")
          basket_contents = delivery.basket_contents.includes(:product)
          panel link_to(BasketContent.model_name.human(count: 2), basket_contents_path(q: { delivery_id_eq: delivery.id })), icon: "sprout" do
            if basket_contents.any?
              div class: "panel-inset" do
                basket_contents.map { |bc| bc.product.name }.sort.to_sentence.html_safe
              end
            else
              div(class: "missing-data") { t("active_admin.empty") }
            end
          end
        end

        active_admin_comments_for(delivery)
      end
    end
  end

  form do |f|
    if f.object.new_record?
      info_pane do
        if Delivery.current_year_ongoing?
          text_node t("active_admin.resources.delivery.ongoing_fiscal_year_guidance_html",
            year: Current.fiscal_year,
            basket: Basket.model_name.human.downcase).html_safe
          text_node " "
        end
        text_node t("active_admin.resources.delivery.fiscal_year_guidance_html").html_safe
      end
    end
    if f.object.new_record? && Delivery.any_extra_year?
      warning_pane do
        t("active_admin.resources.delivery.extra_fiscal_year_warning_html", year: Delivery.extra_year).html_safe
      end
    end

    if f.object.new_record?
      div(
        "data-controller" => "delivery-fiscal-year",
        "data-delivery-fiscal-year-url-value" => fiscal_year_deliveries_path,
        "data-delivery-fiscal-year-start-month-value" => Current.org.fiscal_year_start_month,
        "data-delivery-fiscal-year-current-year-value" => Current.fy_year,
        "data-delivery-fiscal-year-year-template-value" => t("active_admin.resources.delivery.fiscal_year_of_date", year: "__YEAR__")) do
        render partial: "bulk_dates", locals: { f: f, resource: resource, context: self }
      end
    else
      render partial: "bulk_dates", locals: { f: f, resource: resource, context: self }
    end

    if f.object.new_record? && BasketComplement.kept.any?
      f.inputs action: handbook_icon_link("deliveries", anchor: "basket-complements") do
        f.input :basket_complements,
          as: :check_boxes,
          wrapper_html: { class: "legend-title" },
          collection: admin_basket_complements
      end
    end

    f.inputs t(".billing"), icon: "banknotes" do
      f.input :basket_size_price_percentage,
        as: :number,
        step: 1,
        input_html: { min: 0 }
    end

    if feature?("shop")
      f.inputs t("shop.title"), icon: "shopping-basket",
        action: handbook_icon_link("shop", anchor: "opening"),
        "data-controller" => "form-checkbox-toggler" do
        f.input :shop_open,
          as: :boolean,
          input_html: { data: {
            form_checkbox_toggler_target: "checkbox",
            action: "form-checkbox-toggler#toggleInput"
          } }
        f.input :shop_open_for_depot_ids,
          label: Depot.model_name.human(count: 2),
          as: :check_boxes,
          for: Depot,
          required: false,
          collection: admin_depots,
          input_html: {
            data: { form_checkbox_toggler_target: "input" }
          }
      end
    end

    f.inputs t(".details"), icon: "notebook-text" do
      f.input :note, as: :text, input_html: { rows: 3 }
    end

    confirm = if f.object.new_record?
      if f.object.date?
        delivery_create_confirm(f.object.date)
      else
        delivery_bulk_create_confirm(f.object)
      end
    end
    if confirm
      f.actions do
        f.action :submit, button_html: { data: { confirm: confirm } }
        f.cancel_link
      end
    else
      f.actions
    end
  end

  permit_params \
    :note,
    :date,
    :bulk_dates_starts_on, :bulk_dates_ends_on,
    :bulk_dates_weeks_frequency,
    :shop_open,
    :basket_size_price_percentage,
    bulk_dates_wdays: [],
    shop_open_for_depot_ids: [],
    basket_complement_ids: []

  # Redeclaring :destroy replaces ActiveAdmin's default handler. A declaration
  # without a block stores an empty proc, so the POST returns 204 and deletes nothing.
  batch_action :destroy,
    confirm: proc { ActiveAdmin::Localizers.resource(active_admin_config).t(:delete_confirmation) },
    if: proc { destroy_batch_action_available? } do |selection|
    authorize! :batch_action, Delivery

    deliveries = Delivery.where(id: selection).to_a
    blocked_ids = delivery_ids_with_baskets_or_shop_orders(deliveries.map(&:id))
    eligible = deliveries.select { |delivery| delivery_batch_destroyable?(delivery, blocked_ids) }
    if eligible.empty? && deliveries.any?
      raise ActiveAdmin::AccessDenied.new(current_admin, :destroy, deliveries.first)
    end

    eligible.each { |delivery| destroy_resource(delivery) }

    redirect_back fallback_location: collection_path, notice: destroyed_deliveries_notice(eligible)
  end

  batch_action :open_shop, if: proc { shop_batch_actions_available? } do |selection|
    authorize! :batch_action, Delivery
    raise ActiveAdmin::AccessDenied.new(current_admin, :batch_action, Delivery) unless Current.org.feature?("shop")

    Delivery.coming.where(id: selection).update_all(shop_open: true)
    redirect_back fallback_location: collection_path
  end

  batch_action :close_shop, if: proc { shop_batch_actions_available? } do |selection|
    authorize! :batch_action, Delivery
    raise ActiveAdmin::AccessDenied.new(current_admin, :batch_action, Delivery) unless Current.org.feature?("shop")

    Delivery.coming.where(id: selection).update_all(shop_open: false)
    redirect_back fallback_location: collection_path
  end

  collection_action :fiscal_year, method: :get do
    authorize! :create, Delivery
    render html: helpers.delivery_fiscal_year_frame(
      params[:date],
      bulk: helpers.delivery_bulk_preview(params))
  end

  before_action only: :index do
    if params.dig(:q, :during_year).present? && params.dig(:q, :during_year).to_i != Current.fy_year && params[:scope].nil?
      redirect_to url_for(params.to_unsafe_h.merge(scope: :all))
    end
  end

  controller do
    include TranslatedCSVFilename
    include UncachedSendData

    helper_method :coming_delivery_scope?,
      :future_fiscal_year_filter?,
      :shop_batch_actions_available?,
      :destroy_batch_action_available?,
      :delivery_batch_actions_available?,
      :delivery_selectable?,
      :delivery_index_destroyable?,
      :delivery_batch_destroyable?

    def coming_delivery_scope?
      params[:scope].blank? || params[:scope] == "coming"
    end

    def future_fiscal_year_filter?
      params.dig(:q, :during_year).to_i > Current.fy_year
    end

    def shop_batch_actions_available?
      authorized?(:batch_action, Delivery) &&
        Current.org.feature?("shop") &&
        (coming_delivery_scope? || future_fiscal_year_filter?)
    end

    def destroy_batch_action_available?
      authorized?(:batch_action, Delivery) &&
        authorized?(:destroy, Delivery) &&
        (future_fiscal_year_filter? || collection.any? { |delivery| delivery_batch_destroyable?(delivery) })
    end

    def delivery_batch_actions_available?
      destroy_batch_action_available? || shop_batch_actions_available?
    end

    def delivery_selectable?(delivery)
      return true if shop_batch_actions_available? && delivery.coming?

      delivery_batch_destroyable?(delivery)
    end

    def delivery_index_destroyable?(delivery)
      delivery.can_destroy? &&
        collection_delivery_ids_with_baskets_or_shop_orders.exclude?(delivery.id)
    end

    def delivery_batch_destroyable?(delivery, blocked_ids = collection_delivery_ids_with_baskets_or_shop_orders)
      return false unless authorized?(:destroy, delivery)

      delivery.fy_year > Current.fy_year || blocked_ids.exclude?(delivery.id)
    end

    def collection_delivery_ids_with_baskets_or_shop_orders
      @collection_delivery_ids_with_baskets_or_shop_orders ||=
        delivery_ids_with_baskets_or_shop_orders(collection.map(&:id))
    end

    def delivery_ids_with_baskets_or_shop_orders(ids)
      return Set.new if ids.empty?

      basket_ids = Basket.where(delivery_id: ids).distinct.pluck(:delivery_id)
      order_ids = Shop::Order.where(delivery_type: "Delivery", delivery_id: ids).distinct.pluck(:delivery_id)
      Set.new(basket_ids + order_ids)
    end

    def destroyed_deliveries_notice(deliveries)
      destroyed = deliveries.count(&:destroyed?)
      return if destroyed.zero?

      I18n.t(
        "active_admin.batch_actions.successfully_destroyed",
        count: destroyed,
        model: active_admin_config.resource_label.downcase,
        plural_model: active_admin_config.plural_resource_label(count: destroyed).downcase)
    end

    def apply_sorting(chain)
      if params[:scope] == "past" && !params[:order]
        params[:order] = "date_desc"
      end
      super(chain)
    end

    def show
      depot = Depot.find(params[:depot_id]) if params[:depot_id].present?
      super do |success, _failure|
        success.html
        success.xlsx do
          xlsx =
            if params[:shop]
              XLSX::Shop::OrderItem.new(resource.shop_orders.all_without_cart, nil, depot: depot)
            else
              XLSX::Delivery.new(resource, depot)
            end
          send_data xlsx.data,
            content_type: xlsx.content_type,
            filename: xlsx.filename
        end
        success.pdf do
          pdf = PDF::Delivery.new(resource, depot)
          send_data pdf.render,
            content_type: pdf.content_type,
            filename: pdf.filename,
            disposition: "inline"
        end
      end
    end
  end

  config.batch_actions = true
  config.sort_order = "date_asc"
  config.per_page = 52
end
