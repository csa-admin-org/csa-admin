# frozen_string_literal: true

ActiveAdmin.register Membership do
  menu priority: 3, label: -> {
    label = Membership.model_name.human(count: 2)
    [
      icon("calendar-range", title: label, class: "admin-nav-icon is-text"),
      content_tag(:span, label, class: "admin-nav-label is-primary")
    ].join.html_safe
  }

  breadcrumb do
    if params[:action] == "new"
      [ link_to(Membership.model_name.human(count: 2), memberships_path) ]
    elsif params["action"] != "index"
      links = [
        link_to(Member.model_name.human(count: 2), members_path),
        auto_link(resource.member),
        link_to(
          Membership.model_name.human(count: 2),
          memberships_path(q: { member_id_eq: resource.member_id }, scope: :all))
      ]
      if params["action"].in? %W[edit]
        links << auto_link(resource)
      end
      links
    end
  end

  scope :all
  scope :trial, group: :state, if: -> { Current.org.trial_baskets? }
  scope :ongoing, group: :state, default: true
  scope :future, group: :state
  scope :past, group: :state

  filter :during_year,
    as: :select,
    collection: -> { fiscal_years_collection }
  filter :started_on
  filter :ended_on
  filter :id
  filter :member,
    as: :select,
    collection: -> { members_collection(collection) },
    input_html: -> { searchable_select_input_html }
  filter :member_city,
    as: :select,
    collection: -> { member_cities_collection },
    label: -> { Member.human_attribute_name(:city) }
  filter :basket_size,
    as: :select,
    collection: -> { admin_basket_sizes_collection }
  filter :with_memberships_basket_complement,
    as: :select,
    collection: -> { admin_basket_complements_collection },
    label: proc { BasketComplement.model_name.human },
    if: :any_basket_complements?
  filter :depot, as: :select, collection: -> { admin_depots_collection }
  filter :delivery_cycle,
    as: :select,
    collection: -> { admin_delivery_cycles_collection_by_visibility }
  filter :absences_included,
    if: proc { feature?("absence") }
  filter :renewal_state,
    as: :select,
    collection: -> { renewal_states_collection }
  filter :billing_year_division,
    as: :select,
    collection: -> {
      divisions = Membership.pluck(:billing_year_division).uniq.sort
      divisions.map { |i| [ t("billing.year_division.x#{i}"), i ] }
    }
  filter :basket_price_extra,
    label: proc { Current.org.basket_price_extra_title },
    if: proc { basket_price_extra_feature_or_used? }
  filter :activity_participations_accepted, if: proc { feature?("activity") }
  filter :activity_participations_demanded, if: proc { feature?("activity") }
  filter :activity_participations_missing, as: :numeric, if: proc { feature?("activity") }
  filter :with_promotion,
    as: :select,
    collection: -> { admin_promotions_collection },
    label: -> { Promotion.model_name.human }
  filter :with_price_reduction,
    as: :select,
    collection: -> { admin_price_reductions_collection },
    label: -> { PriceReduction.model_name.human },
    if: proc { feature?("price_reductions") }

  includes :member, :price_reduction
  index do
    column :id
    column :member, sortable: "members.name"
    column :started_on, ->(m) { l(m.started_on, format: :number) }, class: "text-right tabular-nums"
    column :ended_on, ->(m) { l(m.ended_on, format: :number) }, class: "text-right tabular-nums"
    if feature?("activity")
      column activities_human_name, ->(m) {
        link_to(
          "#{m.activity_participations_accepted} / #{m.activity_participations_demanded}",
          activity_participations_path(q: {
            member_id_eq: m.member_id,
            during_year: m.fiscal_year
          }, scope: "all"))
      }, sortable: "activity_participations_demanded", class: "text-right"
    end
    column :baskets_count,
      ->(m) { "#{m.past_baskets_count} / #{m.baskets_count}" },
      class: "text-right"
    actions
  end

  sidebar :activity_participations, only: :index, if: -> {
    feature?("activity") && %w[
      activity_participations_accepted_eq
      activity_participations_accepted_gt
      activity_participations_accepted_lt
      activity_participations_demanded_eq
      activity_participations_demanded_gt
      activity_participations_demanded_lt
      activity_participations_missing_eq
      activity_participations_missing_gt
      activity_participations_missing_lt
    ].any? { |a| params.dig(:q, a).present? }
  } do
    side_panel activities_human_name do
      all = memberships_for_sidebar(collection)
      accepted, demanded = all.pick(
        Arel.sql("COALESCE(SUM(activity_participations_accepted), 0)"),
        Arel.sql("COALESCE(SUM(activity_participations_demanded), 0)"))
      {
        accepted: accepted,
        demanded: demanded,
        missing: all.sum(&:activity_participations_missing)
      }.each do |state, count|
        div number_line t("states.activity_participation.#{state}").capitalize, count
      end
    end
  end

  sidebar :billing, only: :index, if: -> { params.dig(:q, :during_year).present? } do
    side_panel t(".billing"), action: handbook_icon_link("billing", anchor: "memberships") do
      all = memberships_for_sidebar(collection)
      total = all.sum(:price)
      invoiced = all.sum(:invoices_amount)
      missing = [ total - invoiced, 0 ].max
      div class: "stack" do
        div do
          div number_line(t(".invoices_done"), cur(invoiced, unit: false), bold: false)
          div number_line(t(".invoices_remaining"), cur(missing, unit: false), bold: false)
          div number_line(t(".total"), cur(total), border_top: true)
        end
        if authorized?(:future_billing, Membership) && missing.positive?
          future_only = all.minimum(:started_on).future?
          latest_created_at = Invoice.membership.maximum(:created_at)
          throttled = latest_created_at && latest_created_at >= 5.seconds.ago
          unless future_only && throttled
            div class: "cluster is-center" do
              panel_button t("active_admin.resource.show.future_billing"),
                future_only ? future_billing_all_memberships_path : nil,
                icon: "banknotes",
                disabled: !future_only,
                disabled_tooltip: t(".future_billing_future_scope_required"),
                params: { ids: all.ids },
                form: { class: "cluster is-center", data: { disable_with_value: t(".invoicing") } },
                data: { confirm: t(".future_billing#{"_with_annual_fee" if feature?("annual_fee")}_confirm") }
            end
          end
        end
      end
    end
  end

  collection_action :future_billing_all, method: :post do
    authorize!(:future_billing, Membership)

    Membership.where(id: params[:ids]).find_each do |membership|
      next unless Billing::InvoicerFuture.new(membership).billable?

      MembershipFutureBillingJob.perform_later(membership)
    end

    redirect_to collection_path, notice: t("active_admin.shared.sidebar_section.invoicing")
  end

  sidebar :basket_price_extra_title, only: :index, if: -> { basket_price_extra_feature_or_used? && params.dig(:q, :during_year).present? } do
    side_panel Current.org.basket_price_extra_title, action: handbook_icon_link("basket_price_extra") do
      coll =
        memberships_for_sidebar(collection)
          .joins(:member)
          .merge(Member.no_salary_basket)
      baskets = Basket.billable.where(membership: coll)
      total = baskets.sum("quantity * price_extra")
      if coll.where("basket_price_extra < 0").any?
        div class: "cluster is-end" do
          sum = baskets.where("price_extra > 0").sum("quantity * price_extra")
          span cur(sum, unit: false), class: "tabular-nums"
        end
        div class: "cluster is-end" do
          sum = baskets.where("price_extra < 0").sum("quantity * price_extra")
          span cur(sum, unit: false), class: "tabular-nums"
        end
        div number_line(t(".amount"), cur(total), border_top: true)
      else
        div number_line(t(".amount"), cur(total))
      end
    end
  end

  sidebar :renewal, only: :index do
    side_panel t(".renewal"), action: handbook_icon_link("membership_renewal") do
      fy_year = params.dig(:q, :during_year).presence&.to_i || Current.fy_year
      renewal = MembershipsRenewal.new(fy_year)
      if !renewal.future_deliveries?
        div t(".no_next_year_deliveries_html",
          fiscal_year: renewal.next_fy.to_s,
          new_delivery_path: new_delivery_path)
      else
        div class: "stack" do
          ul do
            li do
              link_to collection_path(scope: :all, q: { renewal_state_eq: :renewal_pending, during_year: renewal.fy_year }) do
                number_line t(".openable_renewals"), renewal.openable_count
              end
            end
            if MailTemplate.active_template(:membership_renewal)
              li do
                link_to collection_path(scope: :all, q: { renewal_state_eq: :renewal_opened, during_year: renewal.fy_year }) do
                  number_line t(".opened_renewals"), renewal.opened_count
                end
              end
            end
            li do
              link_to collection_path(scope: :all, q: { renewal_state_eq: :renewed, during_year: renewal.fy_year }) do
                number_line t(".renewed_renewals"), renewal.renewed_count
              end
            end
            li do
              end_of_year = renewal.fy.end_of_year
              link_to collection_path(scope: :all, q: { renewal_state_eq: :renewal_canceled, during_year: renewal.fy_year, ended_on_gteq: end_of_year, ended_on_lteq: end_of_year }) do
                number_line t(".canceled_renewals"), renewal.canceled_count
              end
            end
          end
          if renewal.actionable?
            if renewal.renewing?
              div class: "panel-status is-italic" do
                icon("refresh-cw", class: "icon-4") + t(".renewing")
              end
            elsif renewal.opening?
              div class: "panel-status is-italic" do
                icon("send-horizontal", class: "icon-4") + t(".opening")
              end
            else
              div class: "stack is-tight" do
                if renewal.fy == Current.fiscal_year && authorized?(:open_renewal_all, Membership) && MailTemplate.active_template(:membership_renewal)
                  if renewal.openable_count.positive?
                    div do
                      panel_button t(".open_renewal_all_action", count: renewal.openable_count), open_renewal_all_memberships_path,
                        icon: "send-horizontal",
                        params: { year: renewal.fy_year },
                        form: { class: "cluster is-center", data: { disable_with_value: t(".opening") } },
                        data: { confirm: t(".open_renewal_all_confirm", count: renewal.openable_count) }
                    end
                  end
                end
                if authorized?(:renew_all, Membership)
                  reset_count = renewal.custom_activity_participations_reset_count
                  confirm = t(".renew_all_confirm", count: renewal.renewable_count)
                  if reset_count.positive?
                    confirm = [ confirm, t(".renew_all_confirm_reset", count: reset_count) ].join(" ")
                  end
                  div do
                    panel_button t(".renew_all_action", count: renewal.renewable_count), renew_all_memberships_path,
                      icon: "refresh-cw",
                      class: "btn btn-sm btn-light",
                      params: { year: renewal.fy_year },
                      form: { class: "cluster is-center", data: { disable_with_value: t(".renewing") } },
                      data: { confirm: confirm }
                  end
                end
              end
            end
          end
        end
      end
    end
  end

  collection_action :renew_all, method: :post do
    authorize!(:renew_all, Membership)
    year = params.require(:year).to_i
    MembershipsRenewal.new(year).renew_all!
    redirect_to collection_path, notice: t("active_admin.flash.renew_notice")
  rescue MembershipRenewal::MissingDeliveriesError => e
    redirect_to collection_path, alert: e.message
  end

  collection_action :open_renewal_all, method: :post do
    authorize!(:open_renewal_all, Membership)
    year = params.require(:year).to_i
    MembershipsRenewal.new(year).open_all!
    redirect_to collection_path, notice: t("active_admin.flash.open_renewals_notice")
  rescue MembershipRenewal::MissingDeliveriesError => e
    redirect_to collection_path, alert: e.message
  end

  csv do
    column(:id)
    column(:member_id) { |m| m.member&.display_id }
    column(:name) { |m| m.member.name }
    column(:emails) { |m| m.member.emails_array.join(", ") }
    column(:phones) { |m| m.member.phones_array.map { |p| display_phone(p) }.join(", ") }
    column(:city) { |m| m.member.city }
    column(:note) { |m| m.member.note }
    column(:started_on)
    column(:ended_on)
    column(:baskets_count)
    column(:baskets_trial_count, &:trial_baskets_count)
    if feature?("absence")
      column(:absences_included)
      column(:absences_included_used)
      column(:absences_included_remaining)
      column(
        t("active_admin.resources.membership.csv.absences_included_reminder_sent_at"),
        humanize_name: false,
        &:absences_included_reminder_sent_at)
    end
    column(:basket_size) { |m| basket_size_description(m, text_only: true, public_name: false) }
    column(:basket_size_price) { |m| cur(m.basket_size_price, precision: 3) }
    if basket_price_extra_feature_or_used?
      column(Current.org.basket_price_extra_title) { |m|
        if Current.org.basket_price_extra_dynamic_pricing?
          m.basket_price_extra
        else
          cur(m.basket_price_extra)
        end
      }
      column("#{Current.org.basket_price_extra_title} - #{Membership.human_attribute_name(:total)}") { |m| cur(m.baskets_price_extra) }
    end
    column(:basket_quantity)
    if BasketComplement.kept.any?
      column(:basket_complements) { |m|
        basket_complements_description(m.memberships_basket_complements,
          text_only: true,
          public_name: false)
      }
      column(:basket_complements_price)
    end
    column(:depot) { |m| m.depot.name }
    if Depot.prices?
      column(:depot_price) { |m| cur(m.depot_price, precision: 3) }
    end
    column(:delivery_cycle) { |m| m.delivery_cycle.name }
    column(:alternate_depot) { |m| m.alternate_depot&.name }
    if Depot.prices?
      column(:alternate_depot_price) { |m| cur(m.alternate_depot_price, precision: 3) if m.alternate_depot_price }
    end
    column(:alternate_delivery_cycle) { |m| m.alternate_delivery_cycle&.name }
    if feature?("activity")
      column(:activity_participations_demanded, &:activity_participations_demanded)
      column(:activity_participations_accepted, &:activity_participations_accepted)
      column(:activity_participations_missing, &:activity_participations_missing)
    end
    column(:renewal_state) { |m| t("active_admin.status_tag.#{m.renewal_state}") }
    column(:renewed_at)
    column(:renewal_note)
    column(:activity_participations_annual_price_change) { |m| cur(m.activity_participations_annual_price_change) }
    column(:billing_year_division) { |m| t("billing.year_division.x#{m.billing_year_division}") }
    column(:baskets_annual_price_change) { |m| cur(m.baskets_annual_price_change) }
    if BasketComplement.kept.any?
      column(:basket_complements_annual_price_change) { |m| cur(m.basket_complements_annual_price_change) }
    end
    column(:price) { |m| cur(m.price) }
    if feature?("price_reductions")
      column(:price_reduction_name) { |m| m.price_reduction&.name }
      column(:price_reduction_amount) { |m|
        cur(m.membership_price_reduction.amount) if m.membership_price_reduction
      }
    end
    column(:invoices_amount) { |m| cur(m.invoices_amount) }
    column(:missing_invoices_amount) { |m| cur(m.missing_invoices_amount) }
  end

  show do |m|
    columns do
      column do
        next_basket = m.next_basket
        m.member.absences.load if feature?("absence")
        overrides_by_delivery = BasketOverride.by_delivery_id(m.basket_overrides.includes(session: [ :member, :admin ]))
        panel Basket.model_name.human(count: 2),
          icon: "shopping-bag",
          count: basket_panel_count(m),
          count_label: Delivery.model_name.human(count: 2) do
          table_for(m.baskets.preload(
            :membership,
            :delivery,
            :basket_size,
            :depot,
            :complements,
            :absence,
            shift_as_source: :target_delivery,
            baskets_basket_complements: :basket_complement
          ),
            row_html: ->(b) {
              classes = []
              classes << "row-next" if b == next_basket
              classes << "row-absent" if b.absent? || b.empty?
              { class: classes.join(" "), data: { "hover-id": dom_id(b) } }
            },
            class: "table-auto"
          ) do
            column(:delivery, class: "col-delivery") { |b|
              link_to b.delivery.display_name(format: :number), b.delivery,
                class: ("is-struck" if basket_row_struck?(b))
            }
            column(:description) { |b|
              content_tag(:span,
                b.shifted? ? b.shift_as_source.description : b.description,
                class: ("is-struck" if basket_row_struck?(b)))
            }
            column(:depot) { |b|
              auto_link(b.depot, class: ("is-struck" if basket_row_struck?(b)))
            }
            column do |b|
              div class: "row-actions" do
                ic = "".html_safe
                if (override = overrides_by_delivery[b.delivery_id]) && override.active?
                  ic += popover(dom_id(b, :override), icon_name: "history") do
                    display_basket_override(override) +
                      tag.div(class: "override-actions") do
                        panel_button t(".clear_override"), basket_override_path(override),
                          icon: "undo-2",
                          class: "btn btn-xs destructive",
                          method: :delete
                      end
                  end
                end
                if b.shifted?
                    ic += tag.div(data: {
                      controller: "hover",
                      action: "mouseenter->hover#show mouseleave->hover#hide",
                      "hover-id-value": dom_id(b.shift_as_source.target_basket),
                      "hover-class-value": %w[is-shift-hovered]
                    }) do
                      description = t(".basket_shift_tooltip",
                        target_date: l(b.shift_as_source.target_delivery.date, format: :short))
                      tooltip(dom_id(b), description, icon_name: "redo")
                    end
                end
                if b.shift_declined?
                  ic += tag.div { tooltip(dom_id(b), t(".basket_shift_declined_tooltip"), icon_name: "redo-off") }
                end
                ic + display_basket_state(b)
              end
            end
            column(nil) { |b|
              div class: "data-table-resource-actions" do
                if authorized?(:force, b)
                  link_to force_basket_path(b),
                    method: :post,
                    data: { confirm: t(".force_confirm") },
                    title: t(".force"),
                    aria: { label: t(".force") } do
                      icon "circle-check-big", class: "icon-5"
                    end
                elsif authorized?(:update, b)
                  if authorized?(:unforce, b)
                    span do
                      link_to unforce_basket_path(b),
                        method: :delete,
                        data: { confirm: t(".unforce_confirm") },
                        title: t(".unforce"),
                        aria: { label: t(".unforce") } do
                          icon "circle-off", class: "icon-5"
                        end
                    end
                  end
                  span do
                    link_to edit_basket_path(b),
                      title: t(".edit"),
                      aria: { label: t(".edit") },
                      data: { "table-row-action": "edit" } do
                      icon "square-pen", class: "icon-5"
                    end
                  end
                end
              end
            }
          end
        end
        if feature?("absence") && m.baskets.provisionally_absent.any?
          div class: "panel-footnote footnote is-italic text-sm" do
            content_tag(:span, "* ") + content_tag(:span, t(".provisional_absences"))
          end
        end
      end

      column do
        panel t(".details"), icon: "notebook-text" do
          attributes_table do
            row :id
            row :member
            row(:fiscal_year)
            row(:period) { m.display_period }
            row(:created_at) { l m.created_at, format: :medium }
          end
        end

        panel t(".config"), icon: "sliders-horizontal" do
          attributes_table do
            basket_config_rows(self, m, m.memberships_basket_complements.includes(:basket_complement))
            row :depot
            row(:delivery_cycle) {
              delivery_cycle_link(m.delivery_cycle, fy_year: m.fy_year)
            }
            if m.alternate_depot_id?
              row :alternate_depot
              row(:alternate_delivery_cycle) {
                delivery_cycle_link(m.alternate_delivery_cycle, fy_year: m.fy_year)
              }
            end
          end
        end

        if feature?("absence") && (m.absences_included_annually.positive? || Current.org.basket_shift_enabled? || m.basket_shifts_count.positive?)
          panel link_to(Absence.model_name.human(count: 2), absences_path(q: { member_id_eq: m.member_id, during_year: m.fy_year }, scope: :all)), icon: "tent", count: m.baskets.absent.count, class: "absence-panel" do
            attributes_table do
              if m.absences_included_annually.positive?
                row(:absences_included) {
                  absences_included_usage(m)
                }
                row(:absences_included_reminder_sent_at) { l m.absences_included_reminder_sent_at, format: :medium if m.absences_included_reminder_sent_at }
              end
              if Current.org.basket_shift_enabled? || m.basket_shifts_count.positive?
                row(:basket_shifts) {
                  if Current.org.basket_shifts_annually&.positive?
                    t(".basket_shifts_used", count: m.basket_shifts_count, limit: Current.org.basket_shifts_annually)
                  else
                    m.basket_shifts_count
                  end
                }
              end
              if m.forced_deliveries.any?
                row(:forced_deliveries) {
                  m.forced_deliveries.count
                }
              end
            end
          end
        end

        if Current.fiscal_year >= m.fiscal_year || m.canceled?
          panel Membership.human_attribute_name(:renew), icon: "refresh-cw", state: m.renewal_state, action: handbook_icon_link("membership_renewal") do
            attributes_table do
              if m.renewed?
                row(:renewed_at) { l m.renewed_at.to_date  }
                row(:renewed_membership)
                row :renewal_note
              elsif m.canceled?
                if feature?("annual_fee")
                  row(:renewal_annual_fee) {
                    status_tag(!!m.renewal_annual_fee)
                    span { cur(m.renewal_annual_fee) }
                  }
                end
                row :renewal_note
                if m.ended_on == Current.fiscal_year.end_of_year && authorized?(:mark_renewal_as_pending, m)
                  div class: "panel-action-row" do
                    div do
                      panel_button t(".mark_renewal_as_pending"), mark_renewal_as_pending_membership_path(m),
                        icon: "undo-2",
                        class: "btn btn-sm destructive",
                        data: { confirm: t(".confirm") }
                    end
                  end
                end
              elsif m.renewal_opened?
                row(:renewal_opened_at) { l m.renewal_opened_at.to_date }
                if MailTemplate.active_template?("membership_renewal_reminder")
                  row(:renewal_reminder_sent_at) {
                    if m.renewal_reminder_sent_at
                      l m.renewal_reminder_sent_at.to_date
                    end
                  }
                end
                div class: "panel-action-row" do
                  renew_button(self, m)
                  cancel_renewal_buttons(self, m)
                end
              else
                div class: "panel-action-row" do
                  if Delivery.any_in_year?(m.fy_year + 1)
                    if authorized?(:open_renewal, m) && MailTemplate.active_template(:membership_renewal)
                      div do
                        panel_button t(".open_renewal"), open_renewal_membership_path(m),
                          icon: "send-horizontal",
                          data: { confirm: t(".confirm") }
                      end
                    end
                    renew_button(self, m)
                  end
                  cancel_renewal_buttons(self, m)
                end
              end
            end
          end
        end

        panel Membership.human_attribute_name(:amount), icon: "receipt-text", class: "full-table" do
          if m.member.salary_basket?
            div(class: "missing-data") { t(".salary_basket") }
          elsif m.baskets_count.zero?
            div(class: "missing-data") { t(".no_baskets") }
          else
            attributes_table do
              if m.basket_sizes_price.nonzero?
                row(Basket.model_name.human(count: 2), class: "tabular-nums") {
                  display_price_description(m.basket_sizes_price, basket_sizes_price_info(m, m.baskets))
                }
              end
              if m.baskets_annual_price_change.nonzero?
                row(t(".baskets_annual_price_change"), class: "tabular-nums") {
                  cur(m.baskets_annual_price_change, unit: false)
                }
              end
              if m.basket_complements.any? && m.basket_complements_price.nonzero?
                row(MembershipsBasketComplement.model_name.human(count: m.basket_complements.count), class: "tabular-nums") {
                  display_price_description(
                    m.basket_complements_price,
                    membership_basket_complements_price_info(m))
                }
              end
              if m.basket_complements_annual_price_change.nonzero?
                row(t(".basket_complements_annual_price_change"), class: "tabular-nums") {
                  cur(m.basket_complements_annual_price_change, unit: false)
                }
              end
              if basket_price_extra_present?(m)
                row(:basket_price_extra_title, class: "tabular-nums") {
                  description = baskets_price_extra_info(m, m.baskets, highlight: true)
                  display_price_description(m.baskets_price_extra, description)
                }
              end
              if m.depots_price.nonzero?
                row(Depot.model_name.human(count: m.baskets_count), class: "tabular-nums") {
                  display_price_description(m.depots_price, depots_price_info(m.baskets))
                }
              end
              if m.deliveries_price.nonzero?
                row(Delivery.model_name.human(count: 2), class: "tabular-nums") {
                  display_price_description(m.deliveries_price, delivery_cycle_price_info(m.baskets))
                }
              end
              if feature?("activity") && m.activity_participations_annual_price_change.nonzero?
                row(t(".activity_participations_annual_price_change"), class: "tabular-nums") {
                  cur(m.activity_participations_annual_price_change, unit: false)
                }
              end
              if m.price_reduction_amount.nonzero?
                row(m.price_reduction.name, class: "tabular-nums") {
                  amount = -m.price_reduction_amount
                  if (percentage = m.membership_price_reduction.percentage)
                    text_node display_price_description(amount, price_reduction_percentage_label(percentage))
                  else
                    text_node cur(amount, unit: false)
                  end
                }
              end
              if (redemption = m.promotion_claim)&.billable? && redemption.benefit_amount&.nonzero?
                row(link_to(redemption.public_name, redemption.promotion).html_safe, class: "tabular-nums") {
                  cur(-redemption.benefit_amount, unit: false)
                }
              end
              row(:price, class: "row-rule font-bold tabular-nums") {
                cur(m.price, format: "%u %n")
              }
            end
          end
        end

        panel t(".billing"), icon: "banknotes", action: handbook_icon_link("billing", anchor: "memberships") do
          attributes_table do
            row(:billing_year_division) { t("billing.year_division.x#{m.billing_year_division}") }
            row(:invoices_amount, class: "tabular-nums") {
              link_to(
                cur(m.invoices_amount),
                invoices_path(scope: :all, q: {
                  member_id_eq: resource.member_id,
                  membership_eq: resource.id,
                  entity_type_in: "Membership"
                }))
            }
            row(:missing_invoices_amount, class: "tabular-nums") {
              previsional_details(self, m.missing_invoices_amount, m.previsional_invoicing_amounts)
            }
            invoicer = Billing::Invoicer.new(resource.member, membership: resource, date: Date.tomorrow)
            row(:next_invoice_on) {
              recurring_billing_row_content(self,
                next_date: invoicer.next_date,
                path: recurring_billing_member_path(resource.member),
                authorized: authorized?(:recurring_billing, resource.member) && invoicer.billable?,
                membership: resource)
            }
          end
          if authorized?(:future_billing, resource) && resource.future?
            invoicer = Billing::InvoicerFuture.new(resource)
            if invoicer.billable?
              div class: "panel-action-row" do
                panel_button t(".future_billing"), future_billing_membership_path(resource),
                  icon: "banknote",
                  disabled: !Current.org.iban?,
                  disabled_tooltip: t(".future_billing_iban_missing", iban_type: Current.org.iban_type_name),
                  form: { class: "form-inline" },
                  data: { confirm: t(".future_billing#{"_with_annual_fee" if resource.member.annual_fee&.positive?}_confirm") }
              end
            end
          end
        end

        if feature?("activity")
          panel activities_human_name, icon: "handshake", action: handbook_icon_link("activity") do
            ul class: "counts is-rows" do
              li do
                counter_tag(
                  Membership.human_attribute_name(:activity_participations_demanded_scope),
                  m.activity_participations_demanded)
              end
              %i[future pending validated rejected].each do |scope|
                li do
                  link_to activity_participations_path(scope: scope, q: { member_id_eq: resource.member_id, during_year: resource.fiscal_year.year }) do
                    counter_tag(
                      Membership.human_attribute_name("activity_participations_#{scope}"),
                      m.member.activity_participations.during_year(m.fiscal_year.year).send(scope).sum(:participants_count))
                  end
                end
              end
              li do
                link_to invoices_path(scope: :all, q: { entity_type_in: "ActivityParticipation", member_id_eq: resource.member_id, missing_participations_fiscal_year: resource.fiscal_year.year }) do
                  counter_tag(
                    Membership.human_attribute_name(:activity_participations_paid),
                    m.member.invoices.not_canceled.activity_participations_fiscal_year(m.fiscal_year).sum(:missing_activity_participations_count))
                end
              end
            end
            if authorized?(:clear_activity_participations_demanded, m)
              div class: "panel-action-row" do
                panel_button t(".clear_activity_participations_demanded"), clear_activity_participations_demanded_membership_path(m),
                  icon: "circle-x",
                  form: { class: "form-inline" },
                  data: { confirm: t(".clear_activity_participations_demanded_confirm") }
              end
            end
          end
        end
        render "active_admin/mail_deliveries/panel", mailable: m
        active_admin_comments_for(m)
      end
    end
  end

  form do |f|
    f.semantic_errors :base
    f.inputs t(".details"), icon: "notebook-text" do
      f.input :member,
        collection: members_collection,
        prompt: true,
        input_html: searchable_select_input_html
      div class: "single-line" do
        f.input :started_on, as: :date_picker
        f.input :ended_on, as: :date_picker
      end
    end

    if feature?("annual_fee") && f.object.canceled?
      f.inputs Membership.human_attribute_name(:renew), icon: "refresh-cw" do
        f.input :renewal_annual_fee
      end
    end

    h3 t(".config")
    if resource.new_record?
      para t(".membership_configuration_text"), class: "description is-loose"
    else
      para t(".membership_configuration_warning_text"), class: "description is-tight"
      f.inputs do
        f.input :new_config_from, as: :date_picker, required: true
      end
    end
    deliveries_fieldset = { icon: "calendar" }
    if feature?("absence")
      absences_preview = absences_included_preview_payload(f.object)
      deliveries_fieldset["data-controller"] = "form-absences-included"
      deliveries_fieldset["data-form-absences-included-url-value"] =
        absences_included_preview_memberships_path
    end
    f.inputs Delivery.model_name.human(count: 2), **deliveries_fieldset do
      ol "data-controller" => "form-reset" do
        f.input :depot,
          collection: admin_depots_collection,
          prompt: true,
          input_html: {
            data: { action: "form-reset#reset" }
          }
        if Depot.prices?
          f.input :depot_price,
            hint: true,
            required: false,
            input_html: catalog_price_input_html(f.object.depot_price, f.object.depot&.price)
        end
      end
      ol "data-controller" => "form-reset", class: "form-group" do
        f.input :delivery_cycle,
          collection: admin_delivery_cycles_collection_by_visibility,
          as: :select,
          prompt: true,
          input_html: {
            data: { action: "form-reset#reset" }
          }
        if DeliveryCycle.prices? || f.object.delivery_cycle_price&.positive?
          f.input :delivery_cycle_price,
            required: false,
            input_html: catalog_price_input_html(f.object.delivery_cycle_price, f.object.delivery_cycle&.price)
        end
        if feature?("absence")
          div class: "admin-formula" do
            f.input :absences_included_annually,
              required: false,
              step: 1,
              min: 0,
              hint: absences_included_formula_hint,
              wrapper_html: { class: "admin-formula-annually" },
              input_html: {
                value: activity_participations_annually_form_value(
                  f.object.absences_included_annually,
                  absences_preview[:default_annually]),
                placeholder: absences_preview[:default_annually],
                data: {
                  form_reset_target: "input",
                  form_reset_placeholder: "absencesIncludedAnnually",
                  form_absences_included_target: "annually",
                  "1p_ignore": true
                }
              }
            text_node icon("move-right", class: "admin-formula-arrow")
            text_node absences_included_preview(absences_preview[:included])
            text_node force_annual_formula_input(f, :force_absences_included_annually)
          end
          turbo_frame(
            id: "membership-absences-included",
            class: "is-hidden",
            "data-form-absences-included-target" => "frame") do
            div(
              "data-form-absences-included-target" => "payload",
              "data-default-annually" => absences_preview[:default_annually].to_s,
              "data-included" => absences_preview[:included].to_s)
          end
        end
      end
      li class: "form-group" do
        details class: "arrow-details", open: f.object.alternate_depot_id? ? "open" : nil do
          summary do
            t(".alternate_depot_summary")
          end
          div do
            div class: "cluster is-end" do
              handbook_icon_link("deliveries", anchor: "alternate-depot")
            end
            para t("formtastic.hints.membership.alternate_depot_text_html",
              settings_url: membership_updates_settings_url).html_safe, class: "text-sm is-muted description"
            ol "data-controller" => "form-reset" do
              f.input :alternate_depot,
                collection: admin_depots_collection,
                include_blank: true,
                input_html: {
                  data: { action: "form-reset#reset" }
                }
              if Depot.prices?
                f.input :alternate_depot_price,
                  required: false,
                  input_html: catalog_price_input_html(f.object.alternate_depot_price, f.object.alternate_depot&.price)
              end
              f.input :alternate_delivery_cycle,
                collection: admin_delivery_cycles_collection_by_visibility,
                as: :select,
                include_blank: true
            end
          end
        end
      end
    end
    basket_fieldset = { icon: "shopping-bag" }
    extra_preview = if Current.org.basket_price_extra_dynamic_pricing? && basket_price_extra_for?(f.object)
      basket_fieldset["data-controller"] = "form-basket-price-extra"
      basket_fieldset["data-form-basket-price-extra-url-value"] =
        basket_price_extra_preview_memberships_path
      basket_price_extra_preview_from_membership_record(f.object)
    end
    f.inputs [
      Basket.model_name.human,
      BasketComplement.kept.any? ? Membership.human_attribute_name(:memberships_basket_complements) : nil
    ].compact.to_sentence, **basket_fieldset do
      ol "data-controller" => "form-reset" do
        f.input :basket_size,
          collection: admin_basket_sizes_collection,
          prompt: true,
          input_html: { data: { action: "form-reset#reset" } }
        f.input :basket_size_price,
          hint: true,
          required: false,
          input_html: catalog_price_input_html(f.object.basket_size_price, f.object.basket_size&.price)
      end
      if f.object.fiscal_year_has_basket_size_price_percentage?
        f.input :apply_basket_size_price_percentage, hint: true
      end
      if basket_price_extra_for?(f.object)
        if extra_preview
          div class: "admin-formula" do
            f.input :basket_price_extra,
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
            text_node basket_price_extra_preview(extra_preview[:billed_extra])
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
          f.input :basket_price_extra, required: true, label: Current.org.basket_price_extra_title
        end
      end
      f.input :basket_quantity

      if BasketComplement.kept.any?
        f.has_many :memberships_basket_complements, allow_destroy: true, data: { controller: "form-reset" } do |ff|
          ff.input :basket_complement,
            collection: admin_basket_complements_collection,
            prompt: true,
            input_html: { data: { action: "form-reset#reset" } }
          ff.input :price,
            hint: true,
            required: false,
            input_html: catalog_price_input_html(ff.object.price, ff.object.basket_complement&.price)
          ff.input :quantity
          ff.input :delivery_cycle,
            as: :select,
            collection: admin_delivery_cycles_collection_by_visibility,
            include_blank: true,
            hint: true
        end
      end
    end

    if feature?("activity")
      preview = activity_participations_preview_payload(f.object)
      f.inputs activities_human_name, icon: "handshake",
        action: handbook_icon_link("activity"),
        "data-controller" => "form-reset form-activity-participations",
        "data-form-activity-participations-url-value" => activity_participations_preview_memberships_path do
        div class: "activity-participations-formula" do
          f.input :activity_participations_demanded_annually,
            label: t(".activity_participations_demanded_annually"),
            hint: activity_participations_demanded_formula_hint,
            step: 1,
            min: 0,
            wrapper_html: { class: "activity-participations-annually" },
            input_html: {
              value: activity_participations_annually_form_value(
                f.object.activity_participations_demanded_annually,
                preview[:default_annually]),
              placeholder: preview[:default_annually],
              data: {
                "1p_ignore": true,
                form_activity_participations_target: "annually",
                action: "form-reset#reset"
              }
            }
          text_node icon("move-right", class: "activity-participations-formula-arrow")
          text_node activity_participations_demanded_preview(preview[:demanded])
          text_node force_annual_formula_input(f, :force_activity_participations_demanded_annually)
        end
        f.input :activity_participations_annual_price_change,
          input_html: {
            value: activity_participations_price_change_form_value(f.object) || "",
            placeholder: preview[:default_price_change],
            data: {
              form_reset_target: "input",
              form_activity_participations_target: "priceChange"
            }
          }
        turbo_frame(
          id: "membership-activity-participations",
          class: "is-hidden",
          "data-form-activity-participations-target" => "frame") do
          div(
            "data-form-activity-participations-target" => "payload",
            "data-default-annually" => preview[:default_annually].to_s,
            "data-demanded" => preview[:demanded].to_s,
            "data-default-price-change" => preview[:default_price_change].to_s)
        end
      end
    end

    f.inputs t(".billing"), icon: "banknotes" do
      f.input :billing_year_division,
        as: :select,
        collection: billing_year_divisions_collection,
        prompt: true,
        hint: f.object.renewed?
      f.input :baskets_annual_price_change
      if BasketComplement.kept.any?
        f.input :basket_complements_annual_price_change
      end
      redemption = f.object.promotion_claim
      if !f.object.member&.salary_basket? && (f.object.new_record? || !f.object.trial_only?)
        f.input :promotion_id,
          as: :select,
          label: Promotion.model_name.human,
          collection: promotion_options(redemption&.promotion),
          selected: redemption&.promotion_id,
          include_blank: true,
          hint: promotion_form_hint
      end
    end

    if feature?("price_reductions")
      reduction = membership_price_reduction_selected(f.object)
      preview = price_reduction_preview_payload(f.object, reduction)
      f.inputs PriceReduction.model_name.human, icon: "ticket-percent", data: {
        controller: "form-price-reduction",
        form_price_reduction_url_value: price_reduction_preview_memberships_path,
        form_price_reduction_membership_id_value: f.object.id
      } do
        refusal = price_reduction_field_error(f.object, preview)
        f.input :price_reduction_choice_id,
          as: :select,
          collection: admin_price_reduction_choices(f.object),
          include_blank: true,
          hint: t("formtastic.hints.membership.price_reduction_choice_id_html",
            handbook: price_reduction_handbook_link("cards")),
          wrapper_html: { class: ("error" if refusal.present?) }.compact,
          input_html: {
            data: {
              form_price_reduction_target: "choice",
              action: "change->form-price-reduction#change"
            }
          }
        para preview[:text],
          class: [
            "description",
            ("is-hidden" if preview[:text].blank?)
          ].compact.join(" "),
          "data-form-price-reduction-target" => "preview"
        ul class: [ "errors", ("is-hidden" unless refusal.present?) ].compact.join(" "),
          role: ("alert" if refusal.present?),
          "data-form-price-reduction-target" => "error" do
          li refusal.to_s
        end
        # Detached when there is no grant, so an empty form does not autosave one.
        # fields_for only captures the nested builder; its HTML is written once below.
        grant = f.object.membership_price_reduction
        grant = MembershipPriceReduction.new if grant.nil? || grant.marked_for_destruction?
        grant_form = nil
        f.form_builder.fields_for(:membership_price_reduction, grant) { |nested|
          grant_form = nested
        }
        div(
          class: ("is-hidden" if reduction.nil?),
          "data-form-price-reduction-target" => "rules") do
          text_node grant_form.input(:id, as: :hidden)
          div class: "single-line is-paired", data: { controller: "form-exclusive" } do
            text_node membership_price_reduction_input(
              grant_form, :percentage, reduction, exclusive: true)
            span t("formtastic.or"), class: "single-line-separator"
            text_node membership_price_reduction_input(
              grant_form, :fixed_amount, reduction, exclusive: true)
            para membership_price_reduction_hint(:cut, "programs"), class: "inline-hints"
          end
        end
      end
    end

    f.actions
  end

  permit_params \
    :member_id,
    :basket_size_id, :basket_size_price, :apply_basket_size_price_percentage, :basket_price_extra, :basket_quantity, :baskets_annual_price_change,
    :depot_id, :depot_price, :delivery_cycle_id, :delivery_cycle_price,
    :alternate_depot_id, :alternate_depot_price, :alternate_delivery_cycle_id,
    :billing_year_division,
    :started_on, :ended_on, :renew, :renewal_annual_fee,
    :activity_participations_annual_price_change, :activity_participations_demanded_annually,
    :basket_complements_annual_price_change,
    :absences_included_annually,
    :force_absences_included_annually,
    :force_activity_participations_demanded_annually,
    :new_config_from,
    :price_reduction_choice_id,
    :promotion_id,
    membership_price_reduction_attributes: [
      :id, :percentage, :fixed_amount
    ],
    memberships_basket_complements_attributes: [
      :id, :basket_complement_id,
      :price, :quantity,
      :delivery_cycle_id,
      :_destroy
    ]

  action_item :stop, only: :show, if: -> { authorized?(:stop, resource) } do
    action_button t("active_admin.resource.show.stop"), stop_membership_path(resource),
      icon: "octagon-x",
      class: "destructive",
      data: { confirm: t("active_admin.resource.show.stop_confirm") }
  end

  member_action :open_renewal, method: :post do
    resource.open_renewal!
    redirect_to resource
  rescue MembershipRenewal::MissingDeliveriesError => e
    redirect_to resource, alert: e.message
  end

  member_action :clear_activity_participations_demanded, method: :post do
    resource.clear_activity_participations_demanded!
    redirect_to resource
  end

  member_action :future_billing, method: :post do
    if invoice = Billing::InvoicerFuture.invoice(resource)
      redirect_to invoice
    else
      redirect_back fallback_location: resource
    end
  end

  member_action :stop, method: :post do
    authorize!(:stop, resource)
    resource.stop!
    redirect_to resource, notice: t("active_admin.flash.membership_stop_notice")
  end

  collection_action :activity_participations_preview, method: :get do
    authorize! :read, Membership
    membership = helpers.activity_participations_preview_membership(params[:membership])
    payload = helpers.activity_participations_preview_payload(membership)
    render html: helpers.turbo_frame_tag(
      "membership-activity-participations",
      class: "is-hidden",
      data: { form_activity_participations_target: "frame" }) {
        helpers.tag.div(
          data: {
            form_activity_participations_target: "payload",
            default_annually: payload[:default_annually].to_s,
            demanded: payload[:demanded].to_s,
            default_price_change: payload[:default_price_change].to_s
          })
      }, layout: false
  end

  collection_action :absences_included_preview, method: :get do
    authorize! :read, Membership
    membership = helpers.absences_included_preview_membership(params[:membership])
    payload = helpers.absences_included_preview_payload(membership)
    render html: helpers.turbo_frame_tag(
      "membership-absences-included",
      class: "is-hidden",
      data: { form_absences_included_target: "frame" }) {
        helpers.tag.div(
          data: {
            form_absences_included_target: "payload",
            default_annually: payload[:default_annually].to_s,
            included: payload[:included].to_s
          })
      }, layout: false
  end

  collection_action :price_reduction_preview, method: :get do
    authorize! :read, Membership
    membership = Membership.find_by(id: params[:membership_id]) if params[:membership_id].present?
    reduction = PriceReduction.kept.find_by(id: params[:price_reduction_id])
    render json: helpers.price_reduction_preview_payload(membership, reduction, params)
  end

  collection_action :basket_price_extra_preview, method: :get do
    authorize! :read, Membership
    payload = helpers.basket_price_extra_preview_from_membership(params[:membership])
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

  collection_action :clear_all_activity_participations_demanded, method: :post do
    authorize!(:clear_activity_participations_demanded, Membership)
    fiscal_year = Current.org.fiscal_year_for(params[:year].to_i)
    raise ActiveAdmin::AccessDenied.new(current_admin, :clear_activity_participations_demanded, Membership) unless Current.org.feature?("activity") && fiscal_year.past?

    Membership.during_year(fiscal_year).find_each do |m|
      m.clear_activity_participations_demanded! if authorized?(:clear_activity_participations_demanded, m)
    end
    redirect_back fallback_location: activity_participations_path(q: { during_year: Current.fiscal_year.year })
  end

  member_action :mark_renewal_as_pending, method: :post do
    resource.mark_renewal_as_pending!
    redirect_to resource
  end

  member_action :renew, method: :post do
    resource.renew!
    redirect_to resource
  rescue MembershipRenewal::MissingDeliveriesError => e
    redirect_to resource, alert: e.message
  end

  member_action :cancel, method: :post do
    resource.cancel!
    redirect_to resource
  end

  member_action :cancel_keep_support, method: :post do
    resource.cancel!(renewal_annual_fee: true)
    redirect_to resource
  end

  before_build do |membership|
    membership.activity_participations_annual_price_change = nil
    member = Member.find_by(id: params[:member_id]) if params[:member_id].present?
    if member
      membership.populate_from_waiting_member!(member)
      membership.populate_default_period_from_next_delivery!(delivery_cycle: member.waiting_delivery_cycle, fallback: false)
    else
      membership.member_id ||= smart_referer(:member_id) unless params[:member_id].present?
      membership.populate_default_period_from_next_delivery!
    end
  end

  before_action only: :index do
    if params.dig(:q, :during_year).present? && params.dig(:q, :during_year).to_i != Current.fy_year && params[:scope].nil?
      redirect_to url_for(params.to_unsafe_h.merge(scope: :all))
    end
  end

  controller do
    include ApplicationHelper
    include TranslatedCSVFilename

    before_action :ignore_price_reduction_params, only: %i[create update]

    def create
      super
    rescue ActiveRecord::RecordInvalid
      render :new, status: :unprocessable_entity
    end

    def update
      super
    rescue ActiveRecord::RecordInvalid
      render :edit, status: :unprocessable_entity
    end

    def ignore_price_reduction_params
      return if Current.org.feature?("price_reductions")

      membership = params[:membership]
      return unless membership.respond_to?(:delete)

      membership.delete(:price_reduction_choice_id)
      membership.delete(:membership_price_reduction_attributes)
    end

    def scoped_collection
      collection = super
      return collection unless request.format.csv?

      collection.preload(
        :member,
        :basket_size,
        :depot,
        :delivery_cycle,
        :alternate_depot,
        :alternate_delivery_cycle,
        membership_price_reduction: :price_reduction,
        memberships_basket_complements: :basket_complement)
    end

    def in_paginated_batches(&block)
      collection.reorder(:id).find_in_batches(batch_size: 1000) do |batch|
        Membership.preload_csv_export(batch)
        batch.each { |resource| yield apply_decorator(resource) }
      end
    end

    def apply_filtering(chain)
      super(chain).distinct
    end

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

  config.sort_order = "started_on_desc"
end
