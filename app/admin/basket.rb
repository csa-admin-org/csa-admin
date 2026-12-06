# frozen_string_literal: true

ActiveAdmin.register Basket do
  menu false
  actions :index, :edit, :update

  breadcrumb do
    if params["action"] != "index"
      links = [
        link_to(Member.model_name.human(count: 2), members_path),
        auto_link(resource.membership.member),
        link_to(
          Membership.model_name.human(count: 2),
          memberships_path(q: { member_id_eq: resource.membership.member_id }, scope: :all)),
        auto_link(resource.membership)
      ]
      if params["action"].in? %W[edit]
        links << [ Basket.model_name.human, resource.delivery.display_name(format: :number) ].join(" ").html_safe
      end
      links
    end
  end

  filter :delivery, as: :select
  filter :during_year,
    as: :select,
    collection: -> { fiscal_years_collection }

  includes :delivery, :basket_size, :depot, baskets_basket_complements: :basket_complement, membership: :member

  form do |f|
    if f.object.shifted?
      panel t(".basket_shift_title"), class: "basket-shift is-shift", action: handbook_icon_link("absence", anchor: "basket-shift") do
        div class: "panel-shift-body" do
          para t(".basket_shifted_description_html",
            target_date: l(f.object.shift_as_source.target_delivery.date, format: :short),
            target_url: edit_basket_path(f.object.shift_as_source.target_basket)
          ), class: "description"
          para t(".basket_content", content: f.object.shift_as_source.description), class: "text-base"
        end
      end
      f.actions do
        div do
          link_to t(".basket_shift_destroy"), basket_shift_path(f.object.shift_as_source),
            method: :delete,
            class: "action-item-button destructive",
            data: { confirm: t("active_admin.delete_confirmation") }
        end
        cancel_link membership_path(f.object.membership)
      end
    else
      if f.object.can_be_admin_shifted?
        panel t(".basket_shift_title"), class: "basket-shift is-shift", action: handbook_icon_link("absence", anchor: "basket-shift") do
          div class: "panel-shift-body" do
            para basket_shift_panel_text(f.object), class: "description"
            ol do
              f.input :shift_target_basket_id,
                as: :select,
                collection: basket_shift_form_collection(f.object),
                hint: basket_shift_target_hint(f.object),
                include_blank: true
            end
          end
        end
        if f.object.can_only_be_shifted?
          para t(".basket_shift_absences_included_warning"), class: "description is-tight is-italic text-sm"
        end
      end

      if f.object.shifts_as_target.any?
        panel t(".basket_shift_title"), class: "basket-shift is-shift", action: handbook_icon_link("absence", anchor: "basket-shift") do
          div class: "panel-shift-body" do
            para t(".basket_shift_targets_explanation"), class: "description"
            ul class: "disc-list is-outside stack is-tight text-base" do
              shifts = f.object.shifts_as_target.includes(:source_delivery)
              shifts.sort_by { |s| s.source_delivery.date }.each do |shift|
                li do
                  div class: "cluster is-nowrap" do
                    span t(".basket_shift_target_description",
                        source_date: l(shift.source_delivery.date, format: :short),
                        description: shift.description)
                    text_node link_to(basket_shift_path(shift),
                      method: :delete,
                      class: "btn btn-sm destructive-icon-action",
                      title: t(".destroy"),
                      aria: { label: t(".destroy") },
                      data: { confirm: t("active_admin.delete_confirmation") }) {
                        icon "trash", class: "icon-4"
                      }
                  end
                end
              end
            end
          end
        end
      end

      unless f.object.can_only_be_shifted?
        f.inputs Delivery.model_name.human(count: 1), icon: "calendar", "data-controller" => "form-reset" do
          f.input :depot,
            prompt: true,
            collection: admin_depots_collection,
            input_html: { data: { action: "form-reset#reset" } }
          if Depot.prices?
            f.input :depot_price,
              hint: true,
              required: false,
              input_html: catalog_price_input_html(f.object.depot_price, f.object.depot&.price)
          end
          if DeliveryCycle.prices? || f.object.delivery_cycle_price&.positive?
            f.input :delivery_cycle_price, required: false, min: 0
          end
        end
        basket_fieldset = { icon: "shopping-bag" }
        extra_preview = if Current.org.basket_price_extra_dynamic_pricing? && basket_price_extra_for?(f.object)
          basket_fieldset["data-controller"] = "form-basket-price-extra"
          basket_fieldset["data-form-basket-price-extra-url-value"] =
            basket_price_extra_preview_baskets_path
          basket_fieldset["data-form-basket-price-extra-year-value"] =
            f.object.membership.fy_year
          basket_fieldset["data-form-basket-price-extra-delivery-cycle-id-value"] =
            f.object.membership.delivery_cycle_id
          basket_price_extra_preview_from_basket_record(f.object)
        end
        f.inputs [
          Basket.model_name.human,
          BasketComplement.kept.any? ? Membership.human_attribute_name(:memberships_basket_complements) : nil
        ].compact.to_sentence, **basket_fieldset do
          ol "data-controller" => "form-reset" do
            f.input :basket_size,
              prompt: true,
              collection: admin_basket_sizes_collection,
              input_html: { data: { action: "form-reset#reset" } }
            f.input :basket_size_price,
              hint: true,
              required: false,
              input_html: catalog_basket_size_price_input_html(f.object)
          end
          if basket_price_extra_for?(f.object)
            if extra_preview
              div class: "admin-formula" do
                f.input :price_extra,
                  required: true,
                  label: Current.org.basket_price_extra_title,
                  hint: basket_price_extra_formula_hint,
                  wrapper_html: { class: "admin-formula-annually" },
                  input_html: {
                    data: {
                      form_basket_price_extra_target: "extra",
                      "1p_ignore": true
                    }
                  }
                text_node icon("move-right", class: "admin-formula-arrow")
                text_node basket_price_extra_preview(
                  extra_preview[:billed_extra],
                  input_id: "basket_calculated_price_extra")
              end
              turbo_frame(
                id: "membership-basket-price-extra",
                class: "is-hidden",
                "data-form-basket-price-extra-target" => "frame") do
                div(
                  "data-form-basket-price-extra-target" => "payload",
                  "data-billed-extra" => extra_preview[:billed_extra].to_s)
              end
            else
              f.input :price_extra, required: true, label: Current.org.basket_price_extra_title
            end
          end
          f.input :quantity, wrapper_html: basket_absent_quantity_wrapper(f.object)
          if BasketComplement.kept.any?
            f.has_many :baskets_basket_complements, allow_destroy: true, data: { controller: "form-reset" } do |ff|
              ff.input :basket_complement,
                collection: basket_complements_collection(f.object),
                prompt: true,
                input_html: {
                  data: {
                    action: "form-reset#reset",
                    form_select_options_filter_target: "select"
                  }
                }
              ff.input :price,
                hint: true,
                required: false,
                input_html: catalog_price_input_html(ff.object.price, ff.object.basket_complement&.price)
              ff.input :quantity
            end
          end
        end
      end
      f.actions do
        f.action :submit
        cancel_link membership_path(f.object.membership)
      end
    end
  end

  collection_action :basket_price_extra_preview, method: :get do
    authorize! :read, Basket
    payload = helpers.basket_price_extra_preview_from_basket(params[:basket], year: params[:year])
    render html: helpers.turbo_frame_tag(
      "membership-basket-price-extra",
      class: "is-hidden",
      data: { form_basket_price_extra_target: "frame" }) {
        helpers.tag.div(
          data: {
            form_basket_price_extra_target: "payload",
            billed_extra: payload[:billed_extra].to_s
          })
      }, layout: false
  end

  permit_params \
    :shift_target_basket_id,
    :basket_size_id, :basket_size_price, :price_extra, :quantity,
    :depot_id, :depot_price, :delivery_cycle_price,
    baskets_basket_complements_attributes: %i[
      id basket_complement_id
      price quantity
      _destroy
    ]

  controller do
    include UncachedSendData

    def index
      if request.format.csv?
        authorize! :read, Basket
        exporter = build_csv_exporter
        return send_data exporter.generate,
          filename: exporter.filename,
          type: "text/csv; charset=utf-8"
      end
      super
    end

    def update
      ensure_shift_absence!
      params[:basket]&.slice!(:shift_target_basket_id) if resource.can_only_be_shifted?
      update! do |success, failure|
        success.html { redirect_to resource.membership }
      end
    end

    def scoped_collection
      if params[:action] == "index"
        end_of_association_chain.deliverable
      else
        super
      end
    end

    private

    def ensure_shift_absence!
      target_id = params.dig(:basket, :shift_target_basket_id)
      return if target_id.blank? || target_id == "declined"
      return unless resource.can_be_admin_shifted?

      if target_id.to_s.start_with?("delivery:")
        delivery = resource.admin_off_cycle_shift_deliveries.find { |d|
          d.id.to_s == target_id.delete_prefix("delivery:")
        }
        return unless delivery

        params[:basket][:shift_target_basket_id] =
          resource.membership.create_shift_receptacle!(delivery).id.to_s
      else
        target = resource.membership.baskets.find_by(id: target_id)
        return unless target && resource.admin_shift_target?(target)
      end

      resource.ensure_definite_absence!(admin: current_admin) unless resource.absence_id?
    end

    def build_csv_exporter
      if params[:q][:delivery_id_eq].present?
        delivery = Delivery.find(params[:q][:delivery_id_eq])
        Basket::CSVExporter.new(delivery: delivery)
      elsif params[:q][:during_year].present?
        fiscal_year = Current.org.fiscal_year_for(params[:q][:during_year])
        Basket::CSVExporter.new(fiscal_year: fiscal_year)
      end
    end
  end

  after_update do |basket|
    basket.sync_basket_override!
  end

  member_action :force, method: :post do
    ForcedDelivery.create!(basket: resource)
    redirect_to resource.membership, notice: t(".flash.notice")
  end

  member_action :unforce, method: :delete do
    resource.membership.forced_deliveries.find_by!(delivery: resource.delivery).destroy!
    redirect_to resource.membership, notice: t(".flash.notice")
  end
end
