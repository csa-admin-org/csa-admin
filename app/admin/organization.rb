# frozen_string_literal: true

ActiveAdmin.register Organization do
  menu false

  actions :show, :edit, :update
  config.clear_action_items!

  breadcrumb do
    if params[:action].in? %w[edit update]
      [ link_to(t("active_admin.resources.organization.edit_model"), organization_path) ]
    else
      []
    end
  end

  show title: proc { t("active_admin.resources.organization.edit_model") } do |org|
    groups = organization_setting_groups(org)

    div class: "settings-page", "data-controller" => "settings-anchor settings-nav" do
      nav class: "settings-jump",
        "aria-label" => t("active_admin.resources.organization.edit_model"),
        "data-settings-nav-target" => "nav" do
        div class: "settings-jump-list", "data-settings-nav-target" => "list" do
          groups.each_with_index do |group, index|
            group_id = "settings-group-#{group[:key]}"
            text_node link_to(
              organization_setting_group_title(group),
              "##{group_id}",
              class: (index.zero? ? "settings-jump-link is-active" : "settings-jump-link"),
              aria: (index.zero? ? { current: "location" } : {}),
              data: {
                settings_nav_target: "link",
                group_id: group_id,
                action: "click->settings-nav#select"
              })
          end
        end
      end

      div class: "settings-groups" do
        groups.each do |group|
          group_id = "settings-group-#{group[:key]}"
          title_id = "#{group_id}-title"

          div id: group_id,
            class: "settings-group",
            role: "region",
            "aria-labelledby" => title_id,
            "data-settings-nav-target" => "group" do
            h2 organization_setting_group_title(group), id: title_id, class: "settings-group-title"

            div class: "settings-grid" do
              group[:sections].each do |section|
                off = organization_setting_section_activation?(section, org)
                div id: section[:key],
                  class: (off ? "settings-card is-off" : "settings-card"),
                  "data-settings-anchor-highlight-target" => true do
                  if off
                    panel organization_setting_section_title(section, org),
                      icon: section[:icon],
                      state: :inactive,
                      action: organization_disabled_setting_section_actions(section) do
                      div class: "settings-feature-body" do
                        para organization_disabled_setting_section_hint(section), class: "description"
                        if authorized?(:update, Organization)
                          div class: "settings-card-activate" do
                            text_node organization_disabled_setting_section_primary_action(section)
                          end
                        end
                      end
                    end
                  else
                    panel organization_setting_section_panel_title(section, org),
                      icon: section[:icon],
                      action: organization_setting_section_actions(section, org) do
                      render partial: "active_admin/organization_settings/cards/#{section[:key]}",
                        locals: { org: org, section: section, context: self }
                    end
                  end
                end
              end
            end
          end
        end
      end
    end
  end

  form title: proc { organization_setting_section_title(settings_section) },
    html: { novalidate: true, autocomplete: "off" },
    data: { controller: "code-editor form-autofill-guard", turbo: false } do |f|
    section = settings_section

    text_node autofill_sinks
    text_node hidden_field_tag(:section, section[:key])

    f.semantic_errors :base

    if organization_setting_section_feature?(section)
      render partial: "active_admin/organization_settings/forms/activation",
        locals: { f: f, section: section, context: self }
    end

    render partial: "active_admin/organization_settings/forms/#{section[:key]}",
      locals: { f: f, section: section, context: self }

    f.actions do
      f.action :submit, label: t("active_admin.resources.organization.submit")
      cancel_link organization_path(anchor: section[:key])
    end
  end

  permit_params \
    :name, :host,
    :url, :logo, :email, :phone,
    :email_default_from, :email_footer,
    *I18n.available_locales.map { |l| "basket_i18n_scope_#{l}" },
    :trial_baskets_count,
    :maps_style, :member_form_depot_map,
    :iban, :sepa_creditor_identifier, :bank_reference, :creditor_name,
    :creditor_street, :creditor_city, :creditor_zip,
    :annual_fee, :annual_fee_member_form, :annual_fee_support_member_only,
    :share_price, :shares_number,
    :activity_i18n_scope, :activity_participation_deletion_deadline_in_days,
    :activity_availability_limit_in_days, :activity_price, :activity_phone,
    :activity_participations_form_min, :activity_participations_form_max,
    :activity_participations_form_step,
    :activity_participations_demanded_logic,
    :vat_number, :vat_membership_rate, :vat_activity_rate, :vat_shop_rate,
    :absences_billed, :absence_extra_text_only,
    :absence_notice_period_in_days,
    :absences_included_mode,
    :absences_included_logic,
    :basket_shifts_annually, :basket_shift_deadline_in_weeks,
    :bidding_round_basket_size_price_min_percentage, :bidding_round_basket_size_price_max_percentage,
    :delivery_pdf_member_info,
    :delivery_pdf_member_name_format,
    :delivery_pdf_member_order_mode,
    :delivery_basket_counts_include_absences,
    :shop_admin_only,
    :shop_order_maximum_weight_in_kg, :shop_order_minimal_amount,
    :shop_member_percentages,
    :shop_delivery_open_delay_in_days, :shop_delivery_open_last_day_end_time,
    :shop_order_automatic_invoicing_delay_in_days,
    :shop_invoice_period,
    :recurring_billing_wday,
    :send_closed_invoice,
    :membership_renewal_depot_update,
    :billing_starts_after_first_delivery, :billing_ends_on_last_delivery_fy_month,
    :allow_alternative_depots,
    :member_form_extra_text_only, :member_form_basket_quantity, :member_form_complement_quantities,
    :basket_sizes_member_order_mode, :basket_complements_member_order_mode,
    :depots_member_order_mode, :delivery_cycles_member_order_mode,
    :basket_content_delivery_pdf_visible,
    :basket_content_member_visible,
    :basket_content_member_visible_hours_before,
    :basket_content_member_display_quantity,
    :basket_content_member_display_product_url,
    :basket_price_extras,
    :member_profession_form_mode, :member_come_from_form_mode,
    :membership_depot_update_allowed, :membership_complements_update_allowed,
    :basket_update_limit_in_days,
    :basket_price_extra_dynamic_pricing,
    :new_member_fee,
    :invoice_membership_summary_only,
    :social_network_urls,
    :local_currency_code, :local_currency_membership_annual_fee_only, :local_currency_identifier, :local_currency_wallet, :local_currency_secret,
    *I18n.available_locales.map { |l| "invoice_document_name_#{l}" },
    *I18n.available_locales.map { |l| "invoice_info_#{l}" },
    *I18n.available_locales.map { |l| "invoice_sepa_info_#{l}" },
    *I18n.available_locales.map { |l| "invoice_footer_#{l}" },
    *I18n.available_locales.map { |l| "email_signature_#{l}" },
    *I18n.available_locales.map { |l| "email_footer_#{l}" },
    *I18n.available_locales.map { |l| "delivery_pdf_footer_#{l}" },
    *I18n.available_locales.map { |l| "charter_url_#{l}" },
    *I18n.available_locales.map { |l| "statutes_url_#{l}" },
    *I18n.available_locales.map { |l| "terms_of_service_url_#{l}" },
    *I18n.available_locales.map { |l| "privacy_policy_url_#{l}" },
    *I18n.available_locales.map { |l| "member_form_subtitle_#{l}" },
    *I18n.available_locales.map { |l| "member_form_extra_text_#{l}" },
    *I18n.available_locales.map { |l| "member_form_complements_text_#{l}" },
    *I18n.available_locales.map { |l| "member_form_activity_participations_text_#{l}" },
    *I18n.available_locales.map { |l| "member_form_delivery_cycle_label_#{l}" },
    *I18n.available_locales.map { |l| "shop_invoice_info_#{l}" },
    *I18n.available_locales.map { |l| "shop_delivery_pdf_footer_#{l}" },
    *I18n.available_locales.map { |l| "shop_terms_of_sale_url_#{l}" },
    *I18n.available_locales.map { |l| "shop_text_#{l}" },
    *I18n.available_locales.map { |l| "open_renewal_text_#{l}" },
    *I18n.available_locales.map { |l| "member_form_price_reductions_text_#{l}" },
    *I18n.available_locales.map { |l| "absence_extra_text_#{l}" },
    *I18n.available_locales.map { |l| "basket_price_extra_title_#{l}" },
    *I18n.available_locales.map { |l| "basket_price_extra_public_title_#{l}" },
    *I18n.available_locales.map { |l| "basket_price_extra_text_#{l}" },
    *I18n.available_locales.map { |l| "basket_price_extra_label_#{l}" },
    *I18n.available_locales.map { |l| "basket_price_extra_label_detail_#{l}" },
    *I18n.available_locales.map { |l| "membership_update_text_#{l}" },
    *I18n.available_locales.map { |l| "member_information_title_#{l}" },
    *I18n.available_locales.map { |l| "member_information_text_#{l}" },
    *I18n.available_locales.map { |l| "basket_content_member_title_#{l}" },
    *I18n.available_locales.map { |l| "basket_content_member_note_#{l}" },
    *I18n.available_locales.map { |l| "new_member_fee_description_#{l}" },
    *I18n.available_locales.map { |l| "activity_participations_form_detail_#{l}" },
    invoice_logos: [],
    billing_year_divisions: [],
    features: [],
    membership_renewed_attributes: []

  controller do
    include TranslatedCSVFilename
    include ActivitiesHelper
    include FormsHelper
    include MembersHelper
    include MembershipsHelper
    include OrganizationsHelper
    include ActiveAdmin::OrganizationSettingsHelper
    include ActiveAdmin::LiquidSettingsHelper

    defaults singleton: true

    helper_method :settings_section, :settings_section_key

    before_action :ensure_settings_section!, only: %i[edit update]
    before_action :ensure_editable_settings_section!, only: :edit

    def resource
      get_resource_ivar || begin
        org = Current.org
        authorize_resource! org
        set_resource_ivar org
      end
    end

    def update
      update! do |success, failure|
        success.html { redirect_to organization_path(anchor: settings_section_key) }
        failure.html { render :edit, status: :unprocessable_entity }
      end
    end

    def settings_section_key
      params[:section].presence || params.dig(:organization, :settings_section).presence
    end

    def settings_section
      @settings_section ||= organization_setting_section(settings_section_key)
    end

    def form_details_preview
      authorize! :read, Organization
      placeholders = helpers.form_details_preview_placeholders(
        helpers.form_details_preview_organization(params[:organization]),
        :activity_participations_form_detail)
      render html: helpers.form_details_preview_frame("organization", placeholders)
    end

    def basket_price_extra_preview
      authorize! :update, Current.org
      org = helpers.basket_price_extra_preview_organization(params[:organization])
      render partial: "active_admin/organization_settings/forms/basket_price_extra_preview",
        locals: { org: org },
        layout: false
    end

    def activity_participations_demanded_preview
      authorize! :update, Current.org
      logic = helpers.form_details_preview_attrs(params[:organization])[:activity_participations_demanded_logic]
      simulation = helpers.activity_participations_simulation(logic)
      render partial: "active_admin/organization_settings/forms/logic_simulation",
        locals: { simulation: simulation, kind: :activity },
        layout: false
    end

    def absences_included_preview
      authorize! :update, Current.org
      logic = helpers.form_details_preview_attrs(params[:organization])[:absences_included_logic]
      simulation = helpers.absences_included_simulation(logic)
      render partial: "active_admin/organization_settings/forms/logic_simulation",
        locals: { simulation: simulation, kind: :absence },
        layout: false
    end

    private

    def ensure_settings_section!
      org = resource
      return if settings_section && organization_setting_section_available?(settings_section, org)

      redirect_to organization_path
    end

    def ensure_editable_settings_section!
      return if performed?
      return if organization_setting_section_editable?(settings_section)

      redirect_to organization_path(anchor: settings_section_key)
    end
  end
end
