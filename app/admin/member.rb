# frozen_string_literal: true

ActiveAdmin.register Member do
  menu priority: 2, label: -> {
    label = Member.model_name.human(count: 2)
    [
      icon("users", title: label, class: "admin-nav-icon is-text", aria_hidden: true),
      content_tag(:span, label, class: "admin-nav-label is-primary")
    ].join.html_safe
  }, url: -> { pending_members_menu_path }

  scope :all
  scope :pending, group: :state
  scope :waiting, group: :state, if: -> { Member.waiting_list_available? }
  scope :active, group: :state, default: true
  scope :support, group: :state, if: -> { Current.org.member_support? }
  scope :inactive, group: :state

  filter :id
  filter :name_cont, label: -> { Member.human_attribute_name(:name) }
  filter :street_cont, label: -> { Member.human_attribute_name(:street) }
  filter :note_cont, label: -> { Member.human_attribute_name(:note) }
  filter :with_phone, as: :string
  filter :with_email, as: :string
  filter :with_waiting_depots,
    label: -> { Member.human_attribute_name(:waiting_depot) },
    as: :select,
    collection: -> { admin_depots_collection },
    if: proc { params[:scope] == "waiting" && Current.org.member_form_mode == "membership" && Member.waiting_list_available? }
  filter :shop_depot,
    as: :select,
    collection: -> { admin_depots_collection },
    if: proc { params[:scope] != "inactive" && feature?("shop") }
  filter :shop_delivery_cycle,
    as: :select,
    collection: -> { admin_delivery_cycles_collection },
    if: proc { params[:scope] != "inactive" && feature?("shop") }
  filter :city, as: :select, collection: -> { member_cities_collection }
  filter :country_code, as: :select, collection: -> {
    country_codes = Member.pluck(:country_code).uniq.map(&:presence).compact.sort
    countries_collection(country_codes)
  }
  filter :salary_basket,
    as: :boolean,
    if: proc { params[:scope].in? [ "active", nil ] }
  filter :use_local_currency,
    as: :boolean,
    if: proc { feature?("local_currency") },
    label: -> { t("features.local_currency") }
  filter :annual_fee,
    if: proc { feature?("annual_fee") }
  filter :with_member_card,
    label: -> { MemberCard.model_name.human },
    as: :select,
    collection: -> { PriceReductionCard.order_by_name.map { |card| [ card.name, card.id ] } },
    if: proc { feature?("price_reductions") && PriceReductionCard.any? }
  filter :sepa, as: :boolean, if: proc { Current.org.sepa_configured? }
  filter :balance_amount, as: :numeric

  index do
    column :id, class: "col-secondary"
    if params[:scope] == "waiting"
      column "#", ->(member) { waiting_member_position(member) },
        sortable: :waiting_started_at,
        class: "text-right"
    end
    column :name, ->(member) { auto_link member }
    case Current.org.member_form_mode
    when "membership"
      case params[:scope]
      when "pending", "waiting"
        column Depot.model_name.human(count: Current.org.allow_alternative_depots? ? 2 : 1), ->(member) {
          ([ member.waiting_depot ] + member.waiting_alternative_depots)
            .compact.map(&:name).to_sentence.truncate(50)
        }
      when nil, "all", "active"
        column :next_basket, ->(member) {
          div class: "cluster is-start is-snug" do
            if next_basket = member.next_basket
              a href: url_for(member.next_basket.membership) do
                content_tag(:span, [
                  next_basket.description,
                  next_basket.depot.name
                ].join(" / "))
              end
              status_tag(:trial) if next_basket.trial?
            end
          end
        }
      end
    when "shop"
      column(:shop_depot) unless params[:scope] == "inactive"
    end
    if params[:scope] == "inactive"
      column :city, ->(member) { display_member_city_with_zip(member) }
    end
    column :state, ->(member) { aligned_status_tag(member.state) }, class: "text-right"
    actions class: "col-secondary"
  end

  csv do
    column(:id)
    column(:name)
    column(:state, &:state_i18n_name)
    column(:emails) { |m| m.emails_array.join(", ") }
    column(:phones) { |m| m.phones_array.map(&:phony_formatted).join(", ") }
    if Current.org.languages.many?
      column(:language) { |m| t("languages.#{m.language}") }
    end
    column(:street)
    column(:zip)
    column(:city)
    column(:country_code)
    column(:profession)
    column(:billing_email)
    column(:billing_name)
    column(:billing_street)
    column(:billing_zip)
    column(:billing_city)
    if feature?("annual_fee")
      column(:annual_fee) { |m| cur(m.annual_fee) }
    end
    if feature?("shares")
      column(:shares_number)
      column(:shares_info)
    end
    column(:salary_basket, &:salary_basket?)
    if feature?("local_currency")
      column(I18n.t("features.local_currency"), &:use_local_currency?)
    end
    column(:waiting_started_at)
    column(:waiting_membership_started_on) { |m| m.fresh_waiting_membership_started_on }
    column(:waiting_basket_size) { |m| m.waiting_basket_size&.name }
    if Current.org.member_form_basket_quantity?
      column(:waiting_basket_quantity)
    end
    if BasketComplement.kept.any?
      column(:waiting_basket_complements) { |m|
        basket_complements_description(
          m.members_basket_complements,
          text_only: true,
          public_name: false)
      }
    end
    if feature?("activity")
      column(I18n.t("active_admin.shared.sidebar_section.waiting_attribute", attribute: activities_human_name)) { |m|
        cur(m.waiting_activity_participations_demanded_annually)
      }
    end
    if feature?("basket_price_extra")
      column(I18n.t("active_admin.shared.sidebar_section.waiting_attribute", attribute: Current.org.basket_price_extra_title)) { |m|
        cur(m.waiting_basket_price_extra)
      }
    end
    column(:waiting_depot) { |m| m.waiting_depot&.name }
    column(:waiting_delivery_cycle) { |m| m.waiting_delivery_cycle&.name }
    if Current.org.allow_alternative_depots?
      column(:waiting_alternative_depot_ids) { |m|
        m.waiting_alternative_depots.map(&:name).to_sentence
      }
    end
    if feature?("contact_sharing")
      column(:contact_sharing)
    end
    if feature?("shop")
      column(:shop_depot) { |m| m.shop_depot&.name }
      column(:shop_delivery_cycle) { |m| m.shop_delivery_cycle&.name }
    end
    column(:food_note)
    column(:come_from)
    column(:delivery_note)
    column(:note)
    column(:validated_at)
    column(:created_at)
    column(:invoices_amount) { |m| cur m.invoices_amount }
    column(:payments_amount) { |m| cur m.payments_amount }
    column(:balance_amount) { |m| cur m.balance_amount }
  end

  sidebar_handbook_link("members")

  show do |member|
    columns do
      column do
        if next_basket = member.next_basket
          overlay = HomeDeliveryAddress.for(member, next_basket.delivery)
          panel link_to(Member.human_attribute_name(:next_basket), next_basket.membership).html_safe, icon: "shopping-bag" do
            attributes_table do
              if next_basket.trial?
                row(:state) { aligned_status_tag(:trial) }
              end
              basket_config_rows(self, member.next_basket, member.next_basket.baskets_basket_complements)
              row(:depot) { link_to next_basket.depot.name, next_basket.depot  }
              if overlay
                row(HomeDeliveryAddress.model_name.human) {
                  if authorized?(:update, overlay)
                    a href: edit_home_delivery_address_path(overlay) do
                      display_home_delivery_address(overlay)
                    end
                  else
                    display_home_delivery_address(overlay)
                  end
                }
              end
              row(:delivery) { link_to next_basket.delivery.display_name(format: :long, capitalize: true), next_basket.delivery }
              if feature?("shop")
                shop_order = next_basket.delivery.shop_orders.all_without_cart.find_by(member_id: member.id)
                row(t("shop.title")) { auto_link shop_order }
              end
              row(:delivery_cycle) {
                delivery_cycle_link(next_basket.membership.delivery_cycle,
                  fy_year: next_basket.membership.fy_year)
              }
              row(:membership) { link_to "##{next_basket.membership.id} (#{next_basket.membership.fiscal_year})", next_basket.membership }
            end
          end
        end

        if member.waiting_for_membership? || (member.pending? && member.membership_request?)
          panel member.waiting_for_membership? ? t(".waiting_membership") : Membership.model_name.human,
            icon: member.waiting_for_membership? ? "clock" : "calendar-range" do
            div class: "panel-inset" do
              if notice = waiting_membership_action_notice(member)
                waiting_membership_notice(self, notice, tone: waiting_membership_action_notice_tone(member))
              end
              if member.waiting_price_reduction
                if reason = member.waiting_price_reduction_skip_reason
                  # A missing or expired card is refused on the member form.
                  # Cap, depot, and a discarded program can still change after the save.
                  unless reason == :card
                    waiting_membership_notice(
                      self,
                      t("active_admin.resource.show.price_reduction_skipped", reason: t("price_reductions.skip_reasons.#{reason}")),
                      tone: :warning)
                  end
                end
              end
              waiting_membership_price_estimate(self, member)

              attributes_table do
                row(:basket_size) { auto_link member.waiting_basket_size, member.waiting_basket_description }
                if BasketComplement.kept.any?
                  row(Membership.human_attribute_name(:memberships_basket_complements)) {
                    basket_complements_description(
                      member.members_basket_complements.includes(:basket_complement), text_only: true, public_name: false)
                  }
                end
                if feature?("basket_price_extra")
                  row(Current.org.basket_price_extra_title) { cur(member.waiting_basket_price_extra) }
                end
                if member.waiting_price_reduction
                  row(PriceReduction.model_name.human) { auto_link member.waiting_price_reduction }
                end
                if member.waiting_promotion
                  row(Promotion.model_name.human) { auto_link member.waiting_promotion }
                end
                row(:depot) { auto_link member.waiting_depot }
                row(:delivery_cycle) { delivery_cycle_link(member.waiting_delivery_cycle) }
                if member.direct_membership_start_requested?
                  row(:waiting_membership_started_on) { member.fresh_waiting_membership_started_on }
                end
                if Current.org.allow_alternative_depots? && (member.waiting_for_membership? || Current.org.waiting_list?)
                  row(:waiting_alternative_depot_ids) {
                    member.waiting_alternative_depots.map(&:name).to_sentence
                  }
                end
                if member.waiting_billing_year_division?
                  row(:billing_year_division) {
                    t("billing.year_division.x#{member.waiting_billing_year_division}")
                  }
                end
                if feature?("activity")
                  row(activities_human_name) {
                    waiting = activity_participations_preview_from_waiting_member(member)
                    payload = activity_participations_preview_payload(waiting)
                    annually = member.waiting_activity_participations_demanded_annually
                    annually = payload[:default_annually] if annually.nil?
                    activity_participations_formula_display(annually, payload[:demanded])
                  }
                end
                if member.waiting_for_membership?
                  row("#") { waiting_member_position(member) }
                  row :waiting_started_at
                end
              end
            end
          end
        end

        all_memberships_path = memberships_path(q: { member_id_eq: member.id }, scope: :all)
        memberships = member.memberships.order(started_on: :desc)
        memberships_count = memberships.count
        panel link_to(Membership.model_name.human(count: 2), all_memberships_path), icon: "calendar-range", count: memberships_count do
          if memberships_count.zero?
            div(class: "missing-data") { t(".no_memberships") }
          else
            table_for(memberships.limit(3), class: "table-auto") do
              column(:id) { |m| auto_link m, m.id, data: { "table-row-action": "show" } }
              column(:period, class: "is-nowrap") { |m| display_period(m.date_range, format: :number) }
              if feature?("activity")
                column(activities_human_name, class: "text-right is-nowrap") { |m|
                  link_to(
                    [ m.activity_participations_accepted, m.activity_participations_demanded ].join(" / "),
                    activity_participations_path(q: {
                      member_id_eq: m.member_id,
                      during_year: m.fiscal_year
                    }, scope: "all"))
                }
              end
              column(:baskets_count, class: "text-right") { |m|
                [ m.past_baskets_count, m.baskets_count ].join(" / ")
              }
              column(:status, class: "text-right") { |m|
                aligned_status_tag m.state, label: t("states.membership.#{m.state}")
              }
            end
            if memberships_count > 3
              div show_more_link(all_memberships_path)
            end
          end
        end

        if feature?("shop")
          all_orders_path = shop_orders_path(q: { member_id_eq: member.id }, scope: :all_without_cart)
          orders =
            member
              .shop_orders
              .all_without_cart
              .includes(:delivery, invoice: { pdf_file_attachment: :blob })
              .order(created_at: :desc)
          orders_count = orders.count
          panel link_to(t("shop.title_orders", count: 2), all_orders_path), icon: "shopping-basket", count: orders_count do
            if orders_count.zero?
              div do
                div(class: "missing-data") { t(".no_orders") }
              end
            else
              table_for(orders.limit(3), class: "table-auto") do
                column(:id) { |o| auto_link o, o.id, data: { "table-row-action": "show" } }
                column(:date) { |o| l(o.date, format: :number) }
                column(:delivery) { |o| link_to o.delivery.display_name(format: :number), o.delivery }
                column(:amount, class: "text-right") { |o| cur(o.amount) }
                column(:status, class: "text-right") { |o| aligned_status_tag o.state, label: o.state_i18n_name }
              end
              if orders_count > 3
                div show_more_link(all_orders_path)
              end
            end
          end
        end

        if feature?("activity")
          all_activity_participations_path =
            activity_participations_path(q: { member_id_eq: member.id }, scope: :all)
          activity_participations =
            member.activity_participations.includes(:activity)
              .order("activities.date DESC, activities.start_time DESC")
          activity_participations_count = activity_participations.count
          panel link_to(activities_human_name, all_activity_participations_path), icon: "handshake", count: activity_participations_count do
            if activity_participations_count.zero?
              div(class: "missing-data") { t(".no_activities") }
            else
              table_for(activity_participations.limit(6), class: "table-auto") do
                column(Activity.model_name.human) { |ap|
                  with_note_icon ap.note, reply: ap.note_reply_args do
                    auto_link ap, ap.activity.name, data: { "table-row-action": "show" }
                  end
                }
                column(:participants_short, class: "text-right") { |ap| ap.participants_count }
                column(:state, class: "text-right") { |ap| aligned_status_tag(ap.state) }
              end
              if activity_participations_count > 6
                div show_more_link(all_activity_participations_path)
              end
            end
          end
        end

        all_invoices_path = invoices_path(q: { member_id_eq: member.id }, scope: :all)
        invoices = member.invoices.includes(pdf_file_attachment: :blob).order(date: :desc, id: :desc)
        invoices_count = invoices.count
        panel link_to(Invoice.model_name.human(count: 2), all_invoices_path), icon: "banknotes", count: invoices.count do
          if invoices_count.zero?
            div(class: "missing-data") { t(".no_invoices") }
          else
            table_for(invoices.limit(10), class: "table-auto", row_html: ->(invoice) { { class: invoice.canceled? ? "row-canceled" : "" } }) do
              column(:id, class: "") { |i| auto_link i, i.id, data: { "table-row-action": "show" } }
              column(:date, class: "text-right") { |i| l(i.date, format: :number) }
              column(t(".paid_over_total"), class: "text-right is-nowrap") { |i|
                content_tag(:span, class: "row-actions") do
                [
                    i.canceled? ? content_tag(:span, "– /", class: "text-sm is-nowrap") : content_tag(:span, "#{ccur(i, :paid_amount, unit: false)} /", class: "text-sm is-nowrap is-muted"),
                    content_tag(:span, ccur(i, :amount, unit: false), class: "is-nowrap")
                  ].join.html_safe
                end
              }
              column(:status, class: "text-right") { |i| aligned_status_tag i.state }
            end
            if invoices_count > 10
              div show_more_link(all_invoices_path)
            end
          end
        end

        all_payments_path = payments_path(q: { member_id_eq: member.id }, scope: :all)
        payments = member.payments.includes(:invoice).reorder(date: :desc)
        payments_count = payments.count
        panel link_to(Payment.model_name.human(count: 2), all_payments_path), icon: "banknotes", count: payments_count do
          if payments_count.zero?
            div(class: "missing-data") { t(".no_payments") }
          else
            table_for(payments.limit(10), class: "table-auto") do
              column(:id) { |p| auto_link p, p.id, data: { "table-row-action": "show" } }
              column(:date, class: "text-right") { |p| l(p.date, format: :number) }
              column(:invoice_id, class: "text-right") { |p| p.invoice_id ? auto_link(p.invoice, p.invoice_id) : "–" }
              column(:amount, class: "text-right") { |p| ccur(p, :amount, unit: false) }
              column(:type, class: "text-right") { |p| aligned_status_tag p.state }
            end
            if payments_count > 10
              div show_more_link(all_payments_path)
            end
          end
        end

        if feature?("absence")
          all_absences_path = absences_path(q: { member_id_eq: member.id }, scope: :all)
          absences = member.absences.order(started_on: :desc)
          absences_count = absences.count
          panel link_to(Absence.model_name.human(count: 2), all_absences_path), icon: "tent", count: absences_count do
            if absences_count.zero?
              div(class: "missing-data") { t(".no_absences") }
            else
              table_for(absences.limit(3).includes(baskets: :membership), class: "table-auto") do
                column(:id) { |a| auto_link a, a.id, data: { "table-row-action": "show" } }
                column(:period, class: "is-nowrap") { |a|
                  with_note_icon a.note, reply: a.note_reply_args do
                    display_period(a.date_range, format: :default)
                  end
                }
                column(:deliveries, class: "text-right") { |a| a.baskets.size }
                column(:memberships, class: "text-right") { |a|
                  a.baskets.map(&:membership).uniq.map { |m| auto_link m, m.id }.join(", ").html_safe
                }
              end
              if absences_count > 3
                div show_more_link(all_absences_path)
              end
            end
          end
        end

        all_mail_deliveries_path = mail_deliveries_path(member_id: member.id)
        mail_deliveries = member.mail_deliveries.order(created_at: :desc)
        mail_deliveries_count = mail_deliveries.count
        if mail_deliveries_count > 0
          panel link_to(t(".email_deliveries"), all_mail_deliveries_path), icon: "mails", count: mail_deliveries_count do
            table_for(mail_deliveries.limit(6), class: "table-auto table-mail-deliveries") do
              column(:subject, sortable: false) { |d|
                auto_link d, (d.subject || d.display_name), data: { "table-row-action": "show" }
              }
              column(:created_at, class: "text-right is-nowrap") { |d| l(d.created_at, format: :short) }
              column(:state, class: "text-right") { |d| aligned_status_tag(d.state) }
            end
            if mail_deliveries_count > 6
              div show_more_link(all_mail_deliveries_path)
            end
          end
        end
      end

      column do
        panel t(".details"), icon: "notebook-text" do
          attributes_table do
            row(:id)
            row(:created_at) { l(member.created_at, format: :medium) }
            row(:validated_at) { member.validated_at ? l(member.validated_at, format: :medium) : nil }
            row :validator
          end
        end
        panel t(".member_space"), icon: "circle-user-round",
          action: handbook_icon_link("members", anchor: "cannot-log-in") do
          last_used_at = member.sessions.used.member_initiated.maximum(:last_used_at)

          attributes_table do
            row(Member.human_attribute_name(:last_session_used_at)) {
              if last_used_at
                l(last_used_at, format: :medium)
              else
                span(class: "attributes-table-empty-value") { t(".never_logged_in") }
              end
            }
          end

          div class: "panel-action-row" do
            button_to become_member_path(member),
              type: "button",
              class: "action-item-button action-item-link-button is-compact",
              form: { data: { turbo: false } },
              data: { controller: "become-member", action: "become-member#open" } do
              icon("log-in", class: "icon-4") + t(".open_admin_session")
            end
          end
        end
        if feature?("shop") && (member.use_shop_depot? || member.effective_shop_invoice_period.present?)
          shop_panel = {
            icon: "shopping-basket"
          }
          if member.use_shop_depot?
            shop_panel[:action] = handbook_icon_link("shop", anchor: "access-without-membership")
          end
          panel t("shop.title"), **shop_panel do
            attributes_table do
              if member.use_shop_depot?
                row(:depot) { member.shop_depot }
                row(:delivery_cycle) { delivery_cycle_link(member.shop_delivery_cycle) }
              end
              if label = shop_invoice_period_label(member)
                row(:shop_invoice_period) { label }
              end
            end
          end
        end
        panel Member.human_attribute_name(:contact), icon: "contact-round" do
          overlays = member.home_delivery_addresses.includes(:deliveries).to_a
          coming, past = overlays.partition(&:next_delivery_date)
          overlays = coming.sort_by(&:next_delivery_date) + past.sort_by(&:id)
          attributes_table do
            row :name
            row(:emails) { display_member_emails_with_link(self, member.emails_array) }
            row(:phones) { display_phones_with_link(self, member.phones_array) }
            row(Member.human_attribute_name(:address)) {
              div class: "stack is-tight" do
                div { display_address(member) }
                if overlays.none?(&:next_delivery_date) && HomeDeliveryAddress.visible_on_member?(member) && authorized?(:create, HomeDeliveryAddress)
                  div class: "cluster is-end" do
                    a href: new_home_delivery_address_path(member_id: member.id), class: "btn btn-sm" do
                      icon("clock-fading", class: "icon-4") + t("home_delivery_address.temporary_change")
                    end
                  end
                end
              end
            }
            if overlays.any?
              row(HomeDeliveryAddress.model_name.human) {
                div class: "stack is-tight" do
                  overlays.each do |overlay|
                    attrs = {}
                    attrs[:class] = "is-italic is-faint" unless overlay.next_delivery_date
                    div(**attrs) do
                      if authorized?(:update, overlay)
                        a href: edit_home_delivery_address_path(overlay) do
                          display_home_delivery_address(overlay)
                        end
                      else
                        display_home_delivery_address(overlay)
                      end
                      if next_date = overlay.next_delivery_date
                        div class: "text-sm is-faint" do
                          text_node l(next_date, format: :short)
                        end
                      end
                    end
                  end
                end
              }
            end
            if Current.org.languages.many?
              row(:language) { t("languages.#{member.language}") }
            end
            if feature?("contact_sharing")
              row(:contact_sharing) { aligned_status_tag(member.contact_sharing) }
            end
          end
        end
        panel t(".billing"), icon: "banknotes", action: handbook_icon_link("billing") do
          attributes_table do
            if member.salary_basket?
              row(:salary_basket) { aligned_status_tag(member.salary_basket) }
            end
            if feature?("local_currency")
              row(t("features.local_currency")) { aligned_status_tag(member.use_local_currency) }
            end
            if member.billing_email?
              row(t(".email")) { display_email_with_link(self, member.billing_email) }
            end
            if member.different_billing_info
              row(:name) { member.billing_name }
              row(Member.human_attribute_name(:address)) { display_billing_address(member) }
            end
            if feature?("annual_fee") || member.annual_fee
              row(:annual_fee, class: "tabular-nums") { cur member.annual_fee }
            end
            row(:invoices_amount, class: "tabular-nums") {
              link_to(
                cur(member.invoices_amount),
                invoices_path(q: { member_id_eq: member.id }, scope: :all))
            }
            row(:payments_amount, class: "tabular-nums") {
              link_to(
                cur(member.payments_amount),
                payments_path(q: { member_id_eq: member.id }, scope: :all))
            }
            row(:balance_amount, class: "tabular-nums") {
              if member.balance_amount.zero?
                cur member.balance_amount
              else
                span class: "font-bold" do
                  cur member.balance_amount
                end
              end
              if member.balance_amount.positive?
                div class: "text-sm is-faint" do
                  t("active_admin.resource.show.positive_balance_hint_html",
                    payments_url: handbook_page_path("billing", anchor: "payments"),
                    refund_url: handbook_page_path("billing", anchor: "refund"))
                end
              end
            }
            invoicer = Billing::Invoicer.new(member, date: Date.tomorrow)
            row(:next_invoice_on) {
              recurring_billing_row_content(self,
                next_date: invoicer.next_date,
                path: recurring_billing_member_path(member),
                authorized: authorized?(:recurring_billing, member) && invoicer.billable?,
                membership: invoicer.membership)
            }
          end
        end

        if feature?("price_reductions") && (member.member_cards.any? || PriceReductionCard.any?)
          panel MemberCard.model_name.human(count: 2), icon: "id-card", action: handbook_icon_link("price_reductions", anchor: "cards") do
            if member.member_cards.any?
              ul class: "disc-list is-outside member-card-list" do
                member.member_cards.includes(:price_reduction_card).each do |card|
                  li do
                    span class: "cluster is-snug" do
                      if authorized?(:update, member)
                        a href: edit_member_path(member, anchor: "cards") do
                          card.price_reduction_card.name
                        end
                      else
                        span { card.price_reduction_card.name }
                      end
                      span(class: "text-xs is-faint") { card.number } if card.number.present?
                      span(class: "text-xs is-faint") { l(card.expires_on) } if card.expires_on
                      status_tag(:expired) if card.complete? && !card.valid_on?
                    end
                  end
                end
              end
            else
              div class: "missing-data" do
                if authorized?(:update, member)
                  link_to t("members.accounts.cards.empty"), edit_member_path(member, anchor: "cards")
                else
                  t("members.accounts.cards.empty")
                end
              end
            end
          end
        end

        if Current.org.sepa_configured?
          current_mandate = member.current_sepa_mandate
          panel t(".billing") + " (SEPA)", icon: "banknotes", action: sepa_mandate_panel_actions(current_mandate) do
            if current_mandate
              disabled_value_class = "is-italic is-faint"

              attributes_table do
                row(Invoice.human_attribute_name(:sepa_debtor_name)) do
                  value = member.billing_info(:name)
                  member.sepa_disabled? ? content_tag(:span, value, class: disabled_value_class) : value
                end
                row(:iban) do
                  value = current_mandate.iban_formatted
                  member.sepa_disabled? ? content_tag(:span, value, class: disabled_value_class) : value
                end
                row(:sepa_mandate_id) do
                  value = current_mandate.umr + " (#{l(current_mandate.signed_on)})"
                  member.sepa_disabled? ? content_tag(:span, value, class: disabled_value_class) : value
                end
              end

              if member.sepa_disabled?
                para t(".sepa_disabled_hint"), class: "hint"
              elsif authorized?(:update, member)
                div class: "cluster is-center" do
                  panel_button t(".disable_sepa"), disable_sepa_member_path(member),
                    icon: "circle-off",
                    method: :post,
                    class: "btn btn-sm destructive",
                    data: { confirm: t(".disable_sepa_confirm") }
                end
              end
            else
              div(class: "missing-data") { t("active_admin.empty") }
            end
          end
        end

        if feature?("shares")
          panel t("active_admin.resource.new.shares"), icon: "receipt-text" do
            attributes_table do
              row(Organization.human_attribute_name(:shares_number)) { display_shares_number(member) }
              row(:shares_info) { member.shares_info }
              invoicer = Billing::InvoicerShare.new(member)
              if invoicer.billable?
                row(:next_invoice_on) {
                  recurring_billing_row_content(self,
                    next_date: invoicer.next_date,
                    path: force_share_billing_member_path(member),
                    authorized: authorized?(:force_share_billing, member))
                }
              end
            end
          end
        end

        panel t(".notes"), icon: "notepad-text" do
          attributes_table do
            row :profession
            row(:come_from) { text_format(member.come_from) }
            row :delivery_note
            row(:food_note) { text_format(member.food_note) }
            row(:note) { text_format(member.note) }
          end
        end

        active_admin_comments_for(member)
      end
    end
  end

  form do |f|
    f.inputs Member.human_attribute_name(:contact), icon: "contact-round" do
      f.input :name
      f.input :emails, as: :string
      f.input :phones, as: :string
      f.input :street
      div class: "single-line" do
        f.input :zip, wrapper_html: { class: "col-zip" }
        f.input :city, wrapper_html: { class: "is-full" }
      end
      if HomeDeliveryAddress.visible_on_member?(member) && authorized?(:create, HomeDeliveryAddress)
        li do
          info_pane "clock-fading" do
            span class: "cluster is-spread" do
              span { t("home_delivery_address.form_hint") }
              a href: new_home_delivery_address_path(member_id: member.id), class: "btn btn-sm" do
                icon("plus", class: "icon-4") + t("home_delivery_address.temporary_change")
              end
            end
          end
        end
      end
      f.input :country_code,
        as: :select,
        collection: countries_collection
      language_input(f)
      if feature?("contact_sharing")
        f.input :contact_sharing
      end
    end

    if member.pending? || member.waiting_for_membership? || (member.inactive? && Current.org.waiting_list?)
      waiting_membership_form = member.waiting_for_membership? || member.inactive?
      waiting_preview = if feature?("activity")
        activity_participations_preview_payload(
          activity_participations_preview_from_waiting_member(member))
      end
      waiting_controllers = [ "form-disabler" ]
      waiting_controllers << "form-activity-participations" if feature?("activity")
      extra_preview = if feature?("basket_price_extra") && Current.org.basket_price_extra_dynamic_pricing?
        waiting_controllers << "form-basket-price-extra"
        basket_price_extra_preview_from_waiting_member(member)
      end
      waiting_fieldset_options = {
        icon: waiting_membership_form ? "clock" : "calendar-range",
        "data-controller" => waiting_controllers.join(" ")
      }
      if feature?("activity")
        waiting_fieldset_options["data-form-activity-participations-url-value"] =
          activity_participations_preview_members_path
      end
      if extra_preview
        waiting_fieldset_options["data-form-basket-price-extra-url-value"] =
          basket_price_extra_preview_members_path
      end
      f.inputs waiting_membership_form ? t("active_admin.resource.show.waiting_membership") : Membership.model_name.human,
        **waiting_fieldset_options do
        if member.pending? || member.waiting_for_membership?
          f.input :waiting_membership_started_on,
            as: :date_picker,
            required: false,
            hint: (
              if member.pending? && Current.org.waiting_list?
                t("formtastic.hints.member.waiting_membership_started_on_html")
              elsif member.waiting_for_membership?
                t("formtastic.hints.member.waiting_membership_started_on_activation_html")
              else
                false
              end
            ),
            input_html: {
              value: member.fresh_waiting_membership_started_on,
              min: Date.current,
              data: {
                action: "input->form-disabler#toggleInputs change->form-disabler#toggleInputs",
                form_disabler_invert: true,
                form_disabler_target: "trigger"
              }
            }
        end
        f.input :waiting_depot,
          label: Depot.model_name.human,
          required: false,
          input_html: {
            data: {
              controller: "form-select-options",
              action: "form-select-options#update",
              form_select_options_target_param: "member_waiting_delivery_cycle_id"
            }
          },
          collection: admin_depots_collection(->(d) {
            { data: { form_select_options_values_param: d.delivery_cycle_ids.join(",") } }
          })
        f.input :waiting_delivery_cycle,
          label: DeliveryCycle.model_name.human,
          as: :select,
          collection: admin_delivery_cycles_collection_by_visibility
        if Depot.kept.many? && (member.waiting_for_membership? || Current.org.waiting_list?)
          direct_membership_start = member.direct_membership_start_requested?
          f.input :waiting_alternative_depot_ids,
            collection: admin_depots,
            as: :check_boxes,
            for: Depot,
            hint: false,
            disabled: direct_membership_start ? admin_depots.map(&:id) : [],
            input_html: {
              disabled: direct_membership_start,
              data: { form_disabler_target: "input" }
            },
            wrapper_html: {
              class: ("disabled" if direct_membership_start),
              data: { form_disabler_target: "label" }
            }
        end
        if feature?("price_reductions")
          f.input :waiting_price_reduction,
            collection: PriceReduction.kept.order_by_name,
            include_blank: true,
            required: false
        end
        unless member.salary_basket?
          f.input :waiting_promotion,
            label: Promotion.model_name.human,
            collection: promotion_options(member.waiting_promotion),
            include_blank: true,
            required: false,
            hint: promotion_form_hint
        end
        f.input :waiting_basket_size,
          label: BasketSize.model_name.human,
          collection: admin_basket_sizes_collection,
          required: false
        if Current.org.member_form_basket_quantity? || member.waiting_basket_quantity.present? || member.errors[:waiting_basket_quantity].any?
          f.input :waiting_basket_quantity,
            as: :number,
            label: Membership.human_attribute_name(:basket_quantity),
            required: false,
            input_html: { min: 1, step: 1, placeholder: 1 }
        end
        if feature?("basket_price_extra")
          if extra_preview
            div class: "admin-formula" do
              f.input :waiting_basket_price_extra,
                label: Current.org.basket_price_extra_title,
                required: false,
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
                input_id: "member_waiting_calculated_price_extra")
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
            f.input :waiting_basket_price_extra,
              label: Current.org.basket_price_extra_title,
              required: false
          end
        end
        if BasketComplement.kept.any?
          f.has_many :members_basket_complements, allow_destroy: true do |ff|
            ff.input :basket_complement,
              collection: admin_basket_complements_collection,
              prompt: true
            ff.input :quantity
          end
        end
        if feature?("activity")
          div class: "activity-participations-formula" do
            f.input :waiting_activity_participations_demanded_annually,
              label: "#{activities_human_name} (#{t(".full_year")})",
              min: 0,
              hint: activity_participations_demanded_formula_hint,
              required: false,
              wrapper_html: { class: "activity-participations-annually" },
              input_html: {
                value: activity_participations_annually_form_value(
                  f.object.waiting_activity_participations_demanded_annually,
                  waiting_preview[:default_annually]),
                placeholder: waiting_preview[:default_annually],
                data: {
                  "1p_ignore": true,
                  form_activity_participations_target: "annually"
                }
              }
            text_node icon("move-right", class: "activity-participations-formula-arrow")
            text_node activity_participations_demanded_preview(
              waiting_preview[:demanded],
              input_id: "member_waiting_activity_participations_demanded")
          end
          turbo_frame(
            id: "membership-activity-participations",
            class: "is-hidden",
            "data-form-activity-participations-target" => "frame") do
            div(
              "data-form-activity-participations-target" => "payload",
              "data-default-annually" => waiting_preview[:default_annually].to_s,
              "data-demanded" => waiting_preview[:demanded].to_s,
              "data-default-price-change" => waiting_preview[:default_price_change].to_s)
          end
        end
        f.input :waiting_billing_year_division,
          label: Membership.human_attribute_name(:billing_year_division),
          as: :select,
          collection: billing_year_divisions_collection,
          prompt: true,
          required: false
      end
    end
    if feature?("shop")
      f.inputs t("shop.title"), icon: "shopping-basket" do
        unless member.current_or_future_membership
          f.input :shop_depot,
            label: Depot.model_name.human,
            required: false,
            include_blank: true,
            collection: admin_depots_collection,
            hint: true
          f.input :shop_delivery_cycle,
            label: DeliveryCycle.model_name.human,
            as: :select,
            collection: admin_delivery_cycles_collection,
            required: false,
            include_blank: true,
            hint: true
        end
        f.input :shop_invoice_period,
          **shop_invoice_period_select(member),
          as: :select,
          required: false,
          hint: shop_invoice_period_hint
      end
    end

    f.inputs t("active_admin.resource.show.billing"), icon: "banknotes", data: { controller: "visibility" } do
      f.input :billing_email, type: :email, label: t(".email")
      f.input :different_billing_info, input_html: { data: { action: "visibility#toggle" } }
      ol class: (f.object.different_billing_info ? nil : "is-hidden"), data: { "visibility-target" => "element" } do
        f.input :billing_name, label: Member.human_attribute_name(:name), required: true, input_html: { disabled: !f.object.different_billing_info }
        f.input :billing_street, label: Member.human_attribute_name(:street), required: true, input_html: { disabled: !f.object.different_billing_info }
        div class: "single-line" do
          f.input :billing_zip, label: Member.human_attribute_name(:zip), required: true, input_html: { disabled: !f.object.different_billing_info }, wrapper_html: { class: "col-zip" }
          f.input :billing_city, label: Member.human_attribute_name(:city), required: true, input_html: { disabled: !f.object.different_billing_info }, wrapper_html: { class: "is-full" }
        end
        li class: "subtitle"
      end
      if Current.org.trial_baskets? || f.object.trial_baskets_count != Current.org.trial_baskets_count
        f.input :trial_baskets_count
      end
      f.input :salary_basket, hint: t("formtastic.hints.member.salary_basket_html")
      if feature?("local_currency")
        f.input :use_local_currency
      end
    end

    if Current.org.sepa_configured? && f.object.persisted?
      f.inputs t("active_admin.resource.show.billing") + " (SEPA)", icon: "banknotes" do
        current_mandate = f.object.current_sepa_mandate
        mandate_active = f.object.sepa?

        if current_mandate && f.object.sepa_disabled?
          para t(".sepa_disabled_form_hint"), class: "hint"
        end

        f.fields_for :sepa_mandates, f.object.sepa_mandates.build(
          iban: mandate_active ? current_mandate&.iban : nil,
          umr: mandate_active ? current_mandate&.umr : nil,
          signed_on: mandate_active ? current_mandate&.signed_on : nil
        ) do |sf|
          sf.input :iban,
            placeholder: Billing.iban_placeholder,
            required: false,
            input_html: { value: mandate_active ? f.object.iban_formatted : nil }
          sf.input :umr,
            placeholder: f.object.current_sepa_mandate&.umr || f.object.id&.to_s,
            required: false,
            label: Member.human_attribute_name(:sepa_mandate_id),
            hint: t("formtastic.hints.member.sepa_mandate_id")
          sf.input :signed_on,
            label: Member.human_attribute_name(:sepa_mandate_signed_on),
            as: :date_picker,
            required: false
        end
      end
    end

    if feature?("price_reductions") && PriceReductionCard.any?
      f.inputs MemberCard.model_name.human(count: 2), icon: "id-card", id: "cards" do
        f.has_many :member_cards,
          allow_destroy: true,
          new_record: t("active_admin.resources.member.add_member_card"),
          heading: nil,
          data: { controller: "form-member-card" } do |card_form|
          card = card_form.object
          card.price_reduction_card ||= PriceReductionCard.order_by_name.first if card.new_record?
          type = card.price_reduction_card
          card_form.input :price_reduction_card,
            collection: admin_member_card_type_options,
            include_blank: false,
            required: false,
            input_html: {
              data: {
                action: "change->form-member-card#toggle",
                form_member_card_target: "type"
              }
            }
          card_form.input :name, **member_card_input_options(type&.require_name?, "name")
          card_form.input :number, **member_card_input_options(type&.require_number?, "number")
          card_form.input :expires_on,
            as: :date_picker,
            **member_card_input_options(type&.require_expires_on?, "expiresOn")
        end
      end
    end

    if feature?("annual_fee")
      f.inputs t(".annual_fee"), icon: "calendar-sync" do
        f.input :annual_fee, label: Organization.human_attribute_name(:annual_fee)
      end
    end

    if feature?("shares")
      f.inputs t(".shares"), icon: "receipt-text",
        action: handbook_icon_link("billing", anchor: "share-fields") do
        f.input :existing_shares_number
        if member.shares_number.zero? || member.desired_shares_number.positive?
          f.input :desired_shares_number
        end
        f.input :required_shares_number,
          input_html: {
            value: f.object[:required_shares_number],
            placeholder: f.object.default_required_shares_number
          }
        f.input :shares_info
      end
    end

    f.inputs t("active_admin.resource.show.notes"), icon: "notepad-text" do
      f.input :profession
      f.input :come_from, input_html: { rows: 3 }
      f.input :delivery_note,
        as: :text,
        input_html: { rows: 3 },
        hint: HomeDeliveryAddress.visible_on_member?(member) ? t("formtastic.hints.member.delivery_note_home") : true
      f.input :food_note, input_html: { rows: 3 }
      f.input :note, input_html: { rows: 4   }, placeholder: false
    end

    if f.object.new_record? && MailTemplate.active_template(:member_validated).present?
      f.inputs Admin.human_attribute_name(:notifications), icon: "mail-check" do
        f.input :send_validation_email,
          as: :boolean,
          label: t(".send_validation_email"),
          hint: t("formtastic.hints.member.send_validation_email_html",
            url: mail_template_path(:member_validated),
            new_members_url: new_members_member_url(subdomain: Current.org.members_subdomain))
      end
    end

    f.actions
  end

  permit_params \
    :name, :language, :emails, :phones,
    :street, :city, :zip, :country_code,
    :annual_fee, :salary_basket,
    :billing_email, :trial_baskets_count,
    :different_billing_info,
    :billing_name, :billing_street, :billing_city, :billing_zip,
    :shares_info, :existing_shares_number,
    :desired_shares_number, :required_shares_number,
    :waiting, :waiting_membership_started_on,
    :waiting_basket_size_id, :waiting_basket_quantity, :waiting_basket_price_extra, :waiting_price_reduction_id,
    :waiting_promotion_id,
    :waiting_activity_participations_demanded_annually,
    :waiting_depot_id, :waiting_delivery_cycle_id,
    :waiting_billing_year_division,
    :shop_depot_id, :shop_delivery_cycle_id, :shop_invoice_period,
    :profession, :come_from, :delivery_note, :food_note, :note,
    :contact_sharing,
    :send_validation_email,
    :use_local_currency,
    waiting_alternative_depot_ids: [],
    sepa_mandates_attributes: [ :iban, :umr, :signed_on ],
    members_basket_complements_attributes: [
      :id, :basket_complement_id, :quantity, :_destroy
    ],
    member_cards_attributes: [
      :id, :price_reduction_card_id, :name, :number, :expires_on, :_destroy
    ]

  action_item :mail_deliveries, only: :show do
    action_link nil, mail_deliveries_path(member_id: resource.id),
      title: MailDelivery.model_name.human(count: 2),
      icon: "mails"
  end

  action_item :sessions, only: :show, if: -> { authorized?(:read, Session) } do
    action_link nil, m_sessions_path(q: { member_id_eq: resource.id }, scope: :all),
      icon: "book-key",
      title: Session.model_name.human(count: 2)
  end

  action_item :activate, only: :show, if: -> {
    authorized?(:create_membership, resource) ||
      (resource.activation_waiting_membership_blocked? && authorized?(:create, Membership))
  } do
    action_button t("active_admin.shared.action_items.activate"),
      create_membership_member_path(resource),
      icon: "check",
      disabled: resource.activation_waiting_membership_blocked?,
      disabled_tooltip: activation_waiting_membership_tooltip(resource),
      data: { confirm: t("active_admin.shared.action_items.activate_confirm") }
  end

  action_item :validate, only: :show, if: -> { authorized?(:validate, resource) } do
    action_button t(".validate"), validate_member_path(resource),
      icon: "check",
      disabled: resource.validation_waiting_membership_blocked?,
      disabled_tooltip: validation_waiting_membership_tooltip(resource),
      data: (resource.validation_creates_membership? ? { confirm: t("active_admin.shared.action_items.activate_confirm") } : {})
  end

  action_item :reject, only: :show, if: -> { authorized?(:reject, resource) } do
    action_button t(".reject"), reject_member_path(resource), icon: "x", class: "destructive"
  end

  action_item :deactivate, only: :show, if: -> { authorized?(:deactivate, resource) } do
    action_button t(".deactivate"), deactivate_member_path(resource), icon: "circle-off", class: "destructive"
  end

  config.remove_action_item :destroy

  action_item :destroy, only: :show, if: -> { authorized?(:destroy, resource) } do
    delete_label = I18n.t("active_admin.delete_model")
    if resource.can_delete?
      action_button nil, member_path(resource),
        method: :delete,
        icon: "trash",
        class: "destructive-icon-action",
        title: delete_label,
        aria: { label: delete_label },
        data: { confirm: t(".delete_confirm") }
    elsif resource.can_discard?
      action_button nil, member_path(resource),
        method: :delete,
        icon: "trash",
        class: "destructive-icon-action",
        title: delete_label,
        aria: { label: delete_label },
        data: { confirm: t(".discard_confirm", delay: Member::Anonymization::DELAY_IN_DAYS) }
    end
  end

  action_item :delete_disabled, only: :show, if: -> { resource.inactive? && !resource.can_destroy? } do
    delete_label = I18n.t("active_admin.delete_model")
    action_button nil,
      disabled: true,
      disabled_tooltip: t(".delete_disabled_reason"),
      icon: "trash",
      title: delete_label,
      aria: { label: delete_label }
  end


  action_item :resend_welcome_email, only: :show, if: -> {
    authorized?(:resend_welcome_email, resource) && resource.can_resend_welcome_email?
  } do
    action_button t("active_admin.shared.action_items.resend_welcome_email"),
      resend_welcome_email_member_path(resource),
      icon: "mail",
      data: { confirm: t("active_admin.shared.action_items.resend_welcome_email_confirm") }
  end

  member_action :validate, method: :post do
    result = resource.validate!(current_admin)
    flash[:alert] = t("active_admin.resource.create_membership.price_reduction_skipped") if result.is_a?(Membership) && result.price_reduction_skipped
    redirect_to result.is_a?(Membership) ? result : member_path(resource)
  rescue ActiveRecord::RecordInvalid => e
    flash[:alert] = e.record.errors.full_messages.to_sentence.presence || e.message
    redirect_to member_path(resource)
  end

  collection_action :activity_participations_preview, method: :get do
    authorize! :read, Member
    membership = helpers.activity_participations_preview_from_waiting(params[:member])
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

  collection_action :basket_price_extra_preview, method: :get do
    authorize! :read, Member
    payload = helpers.basket_price_extra_preview_from_waiting(params[:member])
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

  member_action :reject, method: :post do
    resource.reject!
    redirect_to member_path(resource)
  end

  member_action :deactivate, method: :post do
    resource.deactivate!
    redirect_to member_path(resource)
  end

  member_action :create_membership, method: :post do
    membership = resource.create_membership_from_waiting_request!
    flash[:alert] = t(".price_reduction_skipped") if membership.price_reduction_skipped
    redirect_to membership
  rescue ActiveRecord::RecordInvalid => e
    flash[:alert] = e.record.errors.full_messages.to_sentence.presence || e.message
    redirect_to member_path(resource)
  rescue ActiveRecord::StatementInvalid => e
    flash[:alert] = e.message
    redirect_to member_path(resource)
  end

  member_action :disable_sepa, method: :post do
    authorize!(:update, resource)
    resource.disable_sepa!
    redirect_to member_path(resource), notice: t(".flash.notice")
  end

  member_action :resend_welcome_email, method: :post do
    authorize!(:resend_welcome_email, resource)
    raise ActiveAdmin::AccessDenied.new(current_admin, :resend_welcome_email, resource) unless resource.can_resend_welcome_email?

    resource.resend_welcome_email!
    redirect_to member_path(resource), notice: t("active_admin.shared.action_items.resend_welcome_email_notice")
  end

  member_action :become, method: :post do
    session = Session.create!(
      admin_email: current_admin.email,
      member: resource,
      request: request)
    url = members_session_url(
      session.generate_token_for(:redeem),
      subdomain: Current.org.members_subdomain,
      locale: I18n.locale)
    if request.format.json?
      render json: { url: url }
    else
      redirect_to url, allow_other_host: true
    end
  rescue ActiveRecord::RecordInvalid => e
    message = e.record.errors.full_messages.to_sentence.presence || e.message
    if request.format.json?
      render json: { error: message }, status: :unprocessable_entity
    else
      flash[:alert] = message
      redirect_to member_path(resource)
    end
  end

  member_action :recurring_billing, method: :post do
    if invoice = Billing::Invoicer.force_invoice!(resource)
      redirect_to invoice
    else
      redirect_back fallback_location: resource
    end
  end

  member_action :force_share_billing, method: :post do
    if invoice = Billing::InvoicerShare.invoice(resource)
      redirect_to invoice
    else
      redirect_back fallback_location: resource
    end
  end

  controller do
    include TranslatedCSVFilename

    before_action :ignore_price_reduction_params, only: %i[create update]

    def ignore_price_reduction_params
      return if Current.org.feature?("price_reductions")

      member = params[:member]
      return unless member.respond_to?(:delete)

      member.delete(:waiting_price_reduction_id)
      member.delete(:member_cards_attributes)
    end

    def apply_sorting(chain)
      params[:order] ||= "members.waiting_started_at_asc" if params[:scope] == "waiting" && Member.waiting_list_available?
      super
    end

    def scoped_collection
      collection = Member.kept
      if request.format.csv?
        return collection.preload(
          :waiting_basket_size,
          :waiting_depot,
          :waiting_delivery_cycle,
          :waiting_alternative_depots,
          :shop_depot,
          :shop_delivery_cycle,
          members_basket_complements: :basket_complement)
      end

      return collection unless params[:action] == "index"

      case Current.org.member_form_mode
      when "membership"
        if params[:scope].in?(%w[pending waiting])
          collection.preload(:waiting_depot, :waiting_alternative_depots)
        elsif params[:scope].in?([ nil, "all", "active" ])
          collection.preload(
            next_basket: [ :basket_size, :depot, :membership,
              baskets_basket_complements: :basket_complement ])
        else
          collection
        end
      when "shop"
        if params[:scope] == "inactive"
          collection
        else
          collection.preload(:shop_depot, current_or_future_membership: :depot)
        end
      else
        collection
      end
    end

    def create_resource(object)
      run_create_callbacks object do
        object.class.transaction { save_and_validate_resource(object) }
      end
    rescue ActiveRecord::RecordInvalid
      false
    end

    def save_and_validate_resource(object)
      save_resource(object)
      if object.valid?
        object.validate!(current_admin, send_email: object.send_validation_email)
      end
    end
  end

  order_by("name") do |clause|
    config
      .resource_class
      .order_by_name(clause.order)
      .order_values
      .join(" ")
  end

  config.sort_order = "name_asc"
end
