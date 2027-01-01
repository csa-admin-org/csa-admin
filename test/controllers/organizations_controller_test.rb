# frozen_string_literal: true

require "test_helper"

class OrganizationsControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "admin.acme.test"
  end

  def h005_payment_settings
    {
      "protocol" => "H005",
      "downloads" => {
        "payments" => {
          "mode" => "btf",
          "btf" => Billing::EBICS::Btf::Presets.payment_download(country_code: "CH")
        }
      }
    }
  end

  test "read-only admins can view settings overview without edit links" do
    login admins(:external)

    get organization_path

    assert_response :success
    assert_includes response.body, 'id="general"'
    assert_select "[data-controller~='settings-anchor'][data-controller~='settings-nav']"
    assert_select "#settings-group-deliveries_and_shop[role='region'][aria-labelledby='settings-group-deliveries_and_shop-title']"
    assert_select "#settings-group-deliveries_and_shop #delivery_sheets[data-settings-anchor-highlight-target]"
    assert_select "#disabled-features", false
    assert_select "nav.settings-jump[data-settings-nav-target='nav'] a.settings-jump-link", count: 5
    assert_select "nav.settings-jump a.settings-jump-link.is-active[aria-current='location'][href='#settings-group-organization']", count: 1
    assert_not_includes response.body, edit_organization_path(:general)
  end

  test "superadmins can access focused edit links from settings overview" do
    login admins(:super)

    get organization_path

    assert_response :success
    assert_includes response.body, edit_organization_path(:general)
    assert_includes response.body, edit_organization_path(:billing)
  end

  test "settings overview shows read-only bank connection card" do
    BankConnection.delete_all
    login admins(:external)

    get organization_path

    assert_response :success
    assert_select "#bank_connection .panel-title", text: /#{I18n.t("active_admin.resource.form.bank_connection")}/
    assert_select "#bank_connection .panel-title .status-tag[data-status='unconfigured']", text: I18n.t("active_admin.resources.organization.not_configured")
    assert_select "#bank_connection a[href='#{new_bank_connection_path}']", false
    assert_not_includes response.body, edit_organization_path(:bank_connection)
  end

  test "settings overview links to EBICS setup for superadmins without bank connection" do
    BankConnection.delete_all
    login admins(:super)

    get organization_path

    assert_response :success
    assert_select "#bank_connection a[href='#{new_bank_connection_path}']",
      text: I18n.t("active_admin.resources.organization.bank_connection.start_setup", locale: admins(:super).language)
  end

  test "settings overview hides EBICS setup link for unsupported countries" do
    BankConnection.delete_all
    france_org
    login admins(:super)

    get organization_path

    assert_response :success
    assert_select "#bank_connection a[href='#{new_bank_connection_path}']", false
  end

  test "settings overview hides EBICS setup link when a bank connection exists" do
    BankConnection.delete_all
    BankConnection.create!(
      provider: "ebics",
      active: true,
      state: "ready",
      health_status: "healthy",
      credentials: synthetic_ebics_credentials,
      settings: h005_payment_settings)
    login admins(:super)

    get organization_path

    assert_response :success
    assert_select "#bank_connection a[href='#{new_bank_connection_path}']", false
  end

  test "settings overview hides last payment import row while EBICS no-data warning is active" do
    BankConnection.delete_all
    BankConnection.create!(
      provider: "ebics",
      active: true,
      state: "ready",
      health_status: "warning",
      last_no_data_at: 1.hour.ago,
      credentials: synthetic_ebics_credentials,
      settings: {
        "protocol" => "H005",
        "downloads" => {
          "payments" => {
            "mode" => "btf",
            "btf" => Billing::EBICS::Btf::Presets.camt054(service_name: "REP", scope: "CH", version: "04")
          }
        }
      },
      status_details: {
        "onboarding" => {
          "state" => "finalized",
          "finalized_at" => 8.days.ago.iso8601
        }
      })
    login admins(:super)

    get organization_path

    locale = admins(:super).language
    assert_response :success
    assert_select "#bank_connection tr.is-stacked",
      text: /#{Regexp.escape(I18n.t("active_admin.resources.organization.bank_connection.payment_automation_status.no_payment_data", report: "camt.054", locale: locale))}/
    assert_not_includes response.body, I18n.t("active_admin.resources.organization.bank_connection.last_payment_import", locale: locale)
  end

  test "settings overview shows user/partner rejection guidance and retry link for errored EBICS setup" do
    BankConnection.delete_all
    BankConnection.create!(
      provider: "ebics",
      name: "HOSTID",
      active: false,
      state: "errored",
      health_status: "errored",
      last_error_class: "Billing::EBICS::TechnicalError",
      last_error_message: "EBICS onboarding failed during submit_ini (EBICS response 091002)",
      status_details: {
        "onboarding" => {
          "state" => "errored",
          "stage" => "submit_ini",
          "error_return_code" => "091002",
          "failure_reason" => "user_or_partner_rejected"
        }
      })
    login admins(:super)

    get organization_path

    locale = admins(:super).language
    expected_label = I18n.t("active_admin.resources.organization.bank_connection.setup_error_labels.user_or_partner_rejected", locale: locale)
    expected_guidance = CGI.unescapeHTML(
      ActionController::Base.helpers.strip_tags(
        I18n.t("active_admin.resources.organization.bank_connection.support_needed_user_or_partner_rejected_html",
          support_url: support_path,
          locale: locale)))
    assert_response :success
    assert_select "#bank_connection tr.is-stacked .bank-connection-error", text: expected_label
    assert_select "#bank_connection .panel-inset .bank-connection-error", text: /#{Regexp.escape(expected_guidance)}/
    assert_select "#bank_connection a[href='#{new_bank_connection_path}']",
      text: I18n.t("active_admin.resources.organization.bank_connection.retry_setup", locale: locale)
    assert_not_includes response.body, "091002"
    assert_not_includes response.body, "TechnicalError"
    assert_not_includes response.body, "submit_ini"
    assert_not_includes response.body, "Support has been notified"
  end

  test "settings overview shows generic INI rejection guidance and retry link for legacy submit_ini errored setup" do
    BankConnection.delete_all
    BankConnection.create!(
      provider: "ebics",
      name: "HOSTID",
      active: false,
      state: "errored",
      health_status: "errored",
      last_error_class: "Billing::EBICS::TechnicalError",
      last_error_message: "EBICS onboarding failed during submit_ini",
      status_details: {
        "onboarding" => {
          "state" => "errored",
          "stage" => "submit_ini",
          "ini_submit_started_at" => "2026-07-05T10:00:00Z"
        }
      })
    login admins(:super)

    get organization_path

    locale = admins(:super).language
    expected_guidance = CGI.unescapeHTML(
      ActionController::Base.helpers.strip_tags(
        I18n.t("active_admin.resources.organization.bank_connection.support_needed_ini_rejected_html",
          support_url: support_path,
          locale: locale)))
    assert_response :success
    assert_select "#bank_connection tr.is-stacked .bank-connection-error",
      text: I18n.t("active_admin.resources.organization.bank_connection.setup_error_labels.generic", locale: locale)
    assert_select "#bank_connection .panel-inset .bank-connection-error", text: /#{Regexp.escape(expected_guidance)}/
    assert_select "#bank_connection a[href='#{new_bank_connection_path}']",
      text: I18n.t("active_admin.resources.organization.bank_connection.retry_setup", locale: locale)
    assert_not_includes response.body, "TechnicalError"
    assert_not_includes response.body, "submit_ini"
    assert_not_includes response.body, "Support has been notified"
  end

  test "settings overview hides retry link for non-retryable errored EBICS setup" do
    BankConnection.delete_all
    BankConnection.create!(
      provider: "ebics",
      name: "HOSTID",
      active: false,
      state: "errored",
      health_status: "errored",
      last_error_class: "Billing::EBICS::TechnicalError",
      last_error_message: "EBICS onboarding failed during submit_hia",
      status_details: {
        "onboarding" => {
          "state" => "errored",
          "stage" => "submit_hia",
          "ini_submitted_at" => "2026-07-05T10:00:00Z"
        }
      })
    login admins(:super)

    get organization_path

    locale = admins(:super).language
    assert_response :success
    assert_select "#bank_connection tr.is-stacked .bank-connection-error",
      text: I18n.t("active_admin.resources.organization.bank_connection.setup_error_labels.generic", locale: locale)
    assert_select "#bank_connection .panel-inset .bank-connection-error"
    assert_select "#bank_connection a[href='#{new_bank_connection_path}']", false
    assert_not_includes response.body, "TechnicalError"
    assert_not_includes response.body, "submit_hia"
  end

  test "maps settings are listed as optional until activated" do
    login admins(:ultra)

    get organization_path

    assert_response :success
    locale = admins(:ultra).language
    assert_select "#settings-group-memberships #maps.is-off"
    assert_select "#maps.is-off .status-tag[data-status='inactive']",
      text: I18n.t("active_admin.status_tag.inactive", locale: locale)
    assert_select "#maps.is-off a.btn[href='#{edit_organization_path(:maps, activate: true)}']"

    org(features: Current.org.features | [ :maps ])
    depots(:farm).update_columns(visible: true, maps_visible: true, latitude: 46.992979, longitude: 6.931932)
    depots(:bakery).update_columns(visible: false, maps_visible: true, latitude: 46.993979, longitude: 6.932932)

    get organization_path

    assert_response :success
    assert_select "#maps .panel-title", text: I18n.t("features.maps", locale: admins(:ultra).language)
    assert_select "#maps tr[data-row='maps_style'] td", text: I18n.t("maps.styles.positron", locale: admins(:ultra).language)
    assert_select "#maps tr[data-row='member_form_depot_map'] [data-status='no']"

    maps_links = css_select("#maps a")
    coordinates_link = maps_links.find { |link|
      link["href"]&.include?("with_map_coordinates") && !link["href"].include?("maps_visible_eq")
    }
    mapped_link = maps_links.find { |link|
      link["href"]&.include?("with_map_coordinates") && link["href"].include?("maps_visible_eq")
    }
    assert_equal "2", coordinates_link&.text&.squish
    assert_equal "1", mapped_link&.text&.squish
    assert_includes mapped_link["href"], "scope=visible"
    assert_select "#maps.is-off", false
    assert_select "#settings-group-memberships #maps"
  end

  test "maps settings can enable registration depot map" do
    org(features: Current.org.features | [ :maps ])
    login admins(:super)

    patch organization_path, params: {
      section: "maps",
      organization: {
        features: Current.org.features.map(&:to_s),
        maps_style: "dark",
        member_form_depot_map: "1"
      }
    }

    assert_redirected_to organization_path(anchor: "maps")
    assert_equal "dark", Current.org.reload.maps_style
    assert Current.org.member_form_depot_map?
  end

  test "billing settings overview shows disabled recurring billing and fiscal-year period" do
    travel_to "2024-06-01"
    org(
      recurring_billing_wday: nil,
      fiscal_year_start_month: 4,
      billing_starts_after_first_delivery: false,
      billing_ends_on_last_delivery_fy_month: false)
    login admins(:super)

    get organization_path

    assert_response :success
    assert_select "#billing [data-status='disabled']",
      text: I18n.t("active_admin.resource.form.recurring_billing_disabled", locale: admins(:super).language)
    assert_select "#billing", text: /#{I18n.t("active_admin.resources.organization.billing_period", locale: admins(:super).language)}/
    assert_select "#billing", text: /April\s+–\s+March/
    assert_select "#billing", text: /#{Organization.human_attribute_name(:billing_year_divisions, locale: admins(:super).language)}/
    assert_select "#billing .row-send_closed_invoice", false
  end

  test "billing settings overview uses next fiscal year deliveries for period when present" do
    travel_to "2024-06-01"
    org(
      fiscal_year_start_month: 4,
      billing_starts_after_first_delivery: true,
      billing_ends_on_last_delivery_fy_month: true)
    deliveries = Delivery.during_year(Current.fy_year + 1).to_a
    deliveries.each_with_index do |delivery, index|
      delivery.update_column(:date, Date.new(2026, 2, 1) + index.days)
    end
    deliveries.each_with_index do |delivery, index|
      delivery.update_column(:date, Date.new(2025, 5, 1) + index.days)
    end
    deliveries.last.update_column(:date, Date.new(2025, 12, 1))
    login admins(:super)

    get organization_path

    assert_response :success
    assert_select "#billing", text: /May\s+–\s+December/
  end

  test "invoice settings overview escapes creditor address" do
    Current.org.update!(
      creditor_name: "<script>alert('xss')</script>",
      creditor_street: "<b>Main Street</b>",
      creditor_city: "<img src=x>",
      creditor_zip: "1234")
    login admins(:super)

    get organization_path

    assert_response :success
    assert_includes response.body, "&lt;script&gt;alert(&#39;xss&#39;)&lt;/script&gt;"
    assert_includes response.body, "&lt;b&gt;Main Street&lt;/b&gt;"
    assert_includes response.body, "1234 &lt;img src=x&gt;"
    assert_not_includes response.body, "<script>alert('xss')</script>"
    assert_not_includes response.body, "<b>Main Street</b>"
  end

  test "converted optional settings stay disabled when only stale values are configured" do
    org(
      features: [],
      annual_fee: 42,
      share_price: 100,
      shares_number: 3,
      vat_number: "CHE-103.987.077",
      vat_membership_rate: 2.6,
      country_code: "DE",
      sepa_creditor_identifier: "DE98ZZZ09999999999",
      member_information_titles: { "en" => "Member News" })
    login admins(:super)

    get organization_path

    assert_response :success
    {
      "annual_fee" => "pricing_and_fees",
      "member_information" => "organization",
      "shares" => "pricing_and_fees",
      "vat" => "billing_and_payments",
      "sepa" => "billing_and_payments"
    }.each do |section, group|
      assert_select "#settings-group-#{group} ##{section}.is-off"
      assert_select "##{section}.is-off a.btn[href='#{edit_organization_path(section, activate: true)}']"
    end
  end

  test "delivery sheets hide absence counts without the absence feature" do
    org(features: Current.org.features - [ :absence ])
    login admins(:super)

    get edit_organization_path(:delivery_sheets)

    assert_response :success
    assert_select "#organization_delivery_basket_counts_include_absences", false
  end

  test "shop period disables the per-order delay and keeps the stored value" do
    locale = admins(:super).language
    org(
      features: Current.org.features | [ "shop" ],
      shop_order_automatic_invoicing_delay_in_days: 3,
      shop_invoice_period: "month")
    login admins(:super)

    get organization_path

    assert_response :success
    period = I18n.t("shop.group_invoice.periods.month", locale: locale)
    assert_select "#shop tr[data-row='shop_invoice_period']", text: /#{Regexp.escape(period)}/
    assert_select "#shop tr[data-row='shop_order_automatic_invoicing_delay_in_days'] .attributes-table-empty-value", text: "\u2013"
    assert_select "#shop tr[data-row='shop_order_automatic_invoicing_delay_in_days']", text: /\b3\b/, count: 0

    get edit_organization_path(:shop)

    assert_response :success
    assert_select "select[name='organization[shop_invoice_period]'] option[selected][value='month']", text: period
    assert_select "input#organization_shop_order_automatic_invoicing_delay_in_days:not([type=hidden])[disabled][value='3']"
    assert_select "input[type=hidden][id=organization_shop_order_automatic_invoicing_delay_in_days]", count: 0
    assert_select "input[type=hidden][name='organization[shop_order_automatic_invoicing_delay_in_days]']:not([disabled])[value='3']"

    patch organization_path, params: {
      section: "shop",
      organization: {
        shop_invoice_period: "quarter",
        shop_order_automatic_invoicing_delay_in_days: "3"
      }
    }

    assert_redirected_to organization_path(anchor: "shop")
    assert_equal "quarter", Current.org.reload.shop_invoice_period
    assert_equal 3, Current.org.shop_order_automatic_invoicing_delay_in_days
  end

  test "settings overview shows local currency public identifiers but not secret" do
    Current.org.update!(
      features: Current.org.features | [ :local_currency ],
      local_currency_code: "RAD",
      local_currency_identifier: "identifier-to-show",
      local_currency_wallet: "wallet-to-show",
      local_currency_secret: "secret-should-not-appear")
    login admins(:super)

    get organization_path

    assert_response :success
    assert_select "#local_currency" do |elements|
      card_html = elements.first.to_html
      assert_includes card_html, "RAD"
      assert_includes card_html, "identifier-to-show"
      assert_includes card_html, "wallet-to-show"
      assert_not_includes card_html, "secret-should-not-appear"
      assert_not_includes card_html, "local_currency_secret"
    end
  end

  test "focused edit page only renders selected section inputs" do
    login admins(:super)

    get edit_organization_path(:billing)

    assert_response :success
    assert_includes response.body, "organization_recurring_billing_wday"
    assert_includes response.body, "organization_billing_year_divisions"
    assert_not_includes response.body, "organization_features_input"
    assert_not_includes response.body, "organization_member_form_extra_text_en"
    assert_not_includes response.body, "organization_iban"
  end

  test "activity price and description skip password manager autofill" do
    org(features: Current.org.features | [ "activity" ])
    login admins(:super)

    get edit_organization_path(:activity)

    assert_response :success
    form_attr = css_select(".autofill-sink input[name=organization]").first&.[]("form")
    assert_equal "", form_attr, "sinks must leave the enclosing form or Rack drops _method"
    assert_select "form[autocomplete=off][data-controller~='form-autofill-guard']"
    assert_select "form#edit_organization[method=post]"
    assert_select "form#edit_organization input[name=_method][value=patch]"
    assert_select ".autofill-sink input[name=name][autocomplete=name][form='']"
    assert_select ".autofill-sink input[name=tel][autocomplete=tel][type=tel][form='']"
    assert_select ".autofill-sink input[name=organization][autocomplete=organization][form='']"
    assert_select "input#organization_activity_price[autocomplete=off][data-1p-ignore]"
    assert_select "input#organization_activity_phone[type=tel]", false
    assert_select "input#organization_activity_phone[autocomplete=off][data-1p-ignore]"
    assert_select "input#organization_activity_participations_form_detail_en[autocomplete=off][data-1p-ignore]"
  end

  test "activity form details preview follows the form price and min" do
    org(features: Current.org.features | [ "activity" ])
    login admins(:super)

    get form_details_preview_organization_path, params: {
      organization: {
        activity_price: 99,
        activity_participations_form_min: 1,
        activity_participations_form_max: ""
      }
    }

    assert_response :success
    assert_select "turbo-frame#organization-form-details [data-placeholder-en*='99']"
  end

  test "activity form details preview is blank without min or max" do
    org(features: Current.org.features | [ "activity" ])
    login admins(:super)

    get form_details_preview_organization_path, params: {
      organization: {
        activity_price: 50,
        activity_participations_form_min: "",
        activity_participations_form_max: ""
      }
    }

    assert_response :success
    assert_select "turbo-frame#organization-form-details [data-placeholder-en='']"
  end

  test "remaining focused edit pages render after first-pass grouping" do
    dutch_org
    login admins(:super)

    %w[
      membership_renewal basket_price_extra bidding_round
      waiting_list local_currency new_member_fee
    ].each do |section|
      get edit_organization_path(section)

      assert_response :success, "#{section} settings should render"
    end
  end

  test "disabled feature configure links render activation checked by default" do
    org(features: [])
    login admins(:super)

    get edit_organization_path(:contact_sharing, activate: true)

    assert_response :success
    assert_select "input[name='organization[features][]'][value='contact_sharing'][checked='checked']"
  end

  test "saving a setting-less inactive optional feature activates it" do
    org(features: [])
    login admins(:super)

    patch organization_path, params: {
      section: "contact_sharing",
      organization: { features: [ "contact_sharing" ] }
    }

    assert_redirected_to organization_path(anchor: "contact_sharing")
    assert Current.org.reload.feature?(:contact_sharing)
  end

  test "saving a setting-less active optional feature deactivates it" do
    org(features: [ "contact_sharing" ])
    login admins(:super)

    patch organization_path, params: {
      section: "contact_sharing",
      organization: { features: [ "" ] }
    }

    assert_redirected_to organization_path(anchor: "contact_sharing")
    assert_not Current.org.reload.feature?(:contact_sharing)
  end

  test "unknown edit sections redirect to settings overview" do
    login admins(:super)

    get edit_organization_path(:unknown)

    assert_redirected_to organization_path
  end

  test "saving an inactive optional feature activates it" do
    org(features: [])
    login admins(:super)

    patch organization_path, params: {
      section: "bidding_round",
      organization: {
        features: [ "bidding_round" ],
        bidding_round_basket_size_price_min_percentage: 10,
        bidding_round_basket_size_price_max_percentage: 120
      }
    }

    assert_redirected_to organization_path(anchor: "bidding_round")
    assert Current.org.reload.feature?(:bidding_round)
  end

  test "validation failure in a focused section re-renders the selected section" do
    org(features: [])
    login admins(:super)

    patch organization_path, params: {
      section: "local_currency",
      organization: {
        features: [ "local_currency" ],
        local_currency_code: "",
        local_currency_identifier: "",
        local_currency_wallet: "",
        local_currency_secret: ""
      }
    }

    assert_response :unprocessable_entity
    assert_includes response.body, "organization_local_currency_code"
    assert_includes response.body,
      ERB::Util.html_escape(I18n.t("errors.messages.blank", locale: admins(:super).language))
    assert_not_includes response.body, "organization_member_form_extra_text_en"
    assert_not Current.org.reload.feature?(:local_currency)
  end

  test "activating converted optional setting with missing config re-renders focused section" do
    org(features: (Current.org.features - [ :annual_fee ]).map(&:to_s), annual_fee: nil)
    login admins(:super)

    patch organization_path, params: {
      section: "annual_fee",
      organization: {
        features: [ "annual_fee" ],
        annual_fee: ""
      }
    }

    assert_response :unprocessable_entity
    assert_includes response.body, "organization_annual_fee"
    assert_includes response.body,
      ERB::Util.html_escape(I18n.t("errors.messages.blank", locale: admins(:super).language))
    assert_not_includes response.body, "organization_member_form_extra_text_en"
    assert_not Current.org.reload.feature?(:annual_fee)
  end

  test "basket_price_extra edit renders structured row editor, preview, and collapsed advanced liquid by default" do
    org(
      features: Current.org.features | [ :basket_price_extra ],
      basket_price_extras: [ 0.0, 2.0, 4.0 ],
      basket_price_extra_labels: { "en" => "" },
      basket_price_extra_label_details: { "en" => "{% if extra != 0 %}{{ full_year_price }}{% endif %}" },
      basket_price_extra_dynamic_pricing: nil)
    login admins(:super)

    get edit_organization_path(:basket_price_extra)

    assert_response :success
    assert_select ".bpe-editor-table tbody tr.bpe-editor-row", count: 3
    assert_select ".bpe-preview-radio", count: 3
    assert_select "details.liquid-advanced:not([open])"
  end

  test "activating basket_price_extra with no options pre-fills default 0, 1, 2, 4 rows" do
    org(
      features: (Current.org.features - [ :basket_price_extra ]).map(&:to_s),
      basket_price_extras: [],
      basket_price_extra_labels: {},
      basket_price_extra_label_details: { "en" => "{% if extra != 0 %}{{ full_year_price }}{% endif %}" })
    login admins(:super)

    get edit_organization_path(:basket_price_extra, activate: true)

    assert_response :success
    assert_select ".bpe-editor-table tbody tr.bpe-editor-row", count: 4
    assert_select "input#organization_basket_price_extras[value='0.0, 1.0, 2.0, 4.0']"
    assert_select ".bpe-preview-radio", count: 4
  end

  test "active basket_price_extra with empty options stays empty" do
    org(
      features: Current.org.features | [ :basket_price_extra ],
      basket_price_extras: [])
    login admins(:super)

    get edit_organization_path(:basket_price_extra)

    assert_response :success
    assert_select ".bpe-editor-table tbody tr.bpe-editor-row", count: 0
    assert_select "input#organization_basket_price_extras[value='']"
  end

  test "basket_price_extra edit auto-opens advanced liquid when custom liquid or dynamic pricing is set" do
    org(
      features: Current.org.features | [ :basket_price_extra ],
      basket_price_extras: [ 1.0, 2.0 ],
      basket_price_extra_dynamic_pricing: "{{ extra | times: 2 }}")
    login admins(:super)

    get edit_organization_path(:basket_price_extra)

    assert_response :success
    assert_select "details.liquid-advanced[open]"
  end

  test "basket_price_extra_preview renders live radio cards and catches liquid syntax errors" do
    login admins(:super)

    post basket_price_extra_preview_organization_path, params: {
      organization: {
        basket_price_extras: "0, 5",
        basket_price_extra_public_title_en: "Solidarity",
        basket_price_extra_label_en: "{% case extra %}\n{% when 5 %}Supporter\n{% endcase %}",
        basket_price_extra_label_detail_en: "{% if extra != 0 %}{{ full_year_price }}{% endif %}"
      }
    }

    assert_response :success
    assert_select ".bpe-preview-legend", text: "Solidarity"
    assert_select ".bpe-choice-title", text: "Base price"
    assert_select ".bpe-choice-title", text: "Supporter"

    post basket_price_extra_preview_organization_path, params: {
      organization: {
        basket_price_extras: "0, 5",
        basket_price_extra_label_en: "{% if extra == 0 %}Broken"
      }
    }

    assert_response :success
    assert_select ".liquid-preview-error"

    post basket_price_extra_preview_organization_path, params: {
      organization: {
        basket_price_extras: "1, 2",
        basket_price_extra_dynamic_pricing: "{{ extra | times: 2 }}"
      }
    }

    assert_response :success
    assert_select ".bpe-choice-dynamic", count: 2

    post basket_price_extra_preview_organization_path, params: {
      organization: { basket_price_extras: "0, 1e308" }
    }
    assert_response :success
    assert_select ".bpe-preview-radio", count: 1

    post basket_price_extra_preview_organization_path, params: {
      organization: "malformed"
    }
    assert_response :success

    DeliveryCycle.update_all(discarded_at: Time.current)
    post basket_price_extra_preview_organization_path, params: {
      organization: { basket_price_extras: "0, 2" }
    }
    assert_response :success
    assert_select ".bpe-preview-radio", count: 2
  end

  test "saving invalid basket_price_extra label or detail liquid fails with 422 and opens advanced section" do
    org(features: Current.org.features | [ :basket_price_extra ])
    login admins(:super)

    patch organization_path, params: {
      section: "basket_price_extra",
      organization: {
        features: [ "basket_price_extra" ],
        basket_price_extra_label_en: "{% if extra == 0 %}Unclosed"
      }
    }

    assert_response :unprocessable_entity
    assert_select "details.liquid-advanced[open]"
    assert_includes response.body, "Liquid syntax error"

    patch organization_path, params: {
      section: "basket_price_extra",
      organization: {
        features: [ "basket_price_extra" ],
        basket_price_extra_label_detail_en: "{% if extra != 0 %}{{ full_year_price }}"
      }
    }

    assert_response :unprocessable_entity
    assert_select "details.liquid-advanced[open]"
    assert_includes response.body, "Liquid syntax error"
  end

  test "activity edit selects matching preset, hides custom editor, and shows live simulation" do
    travel_to "2024-06-01"
    Current.reset
    org(
      features: Current.org.features | [ :activity ],
      activity_participations_demanded_logic: Organization.activity_participations_demanded_logic_presets["pro_rata_max_deliveries"])
    login admins(:super)

    get edit_organization_path(:activity)

    assert_response :success
    assert_select "input#activity_participations_demanded_logic_preset_pro_rata_max_deliveries[checked]"
    assert_select ".liquid-custom-editor[hidden]"
    assert_select ".liquid-sim-table tbody tr", minimum: 4
  end

  test "activity edit selects custom preset and reveals liquid editor for custom logic" do
    org(
      features: Current.org.features | [ :activity ],
      activity_participations_demanded_logic: "{% if membership.baskets <= 10 %}0{% else %}{{ membership.full_year_activity_participations }}{% endif %}")
    login admins(:super)

    get edit_organization_path(:activity)

    assert_response :success
    assert_select "input#activity_participations_demanded_logic_preset_custom[checked]"
    assert_select ".liquid-custom-editor:not([hidden])"
  end

  test "activity_participations_demanded_preview simulates logic and reports syntax errors" do
    travel_to "2024-06-01" do
      Current.reset
      login admins(:super)

      post activity_participations_demanded_preview_organization_path, params: {
        organization: {
          activity_participations_demanded_logic: Organization.activity_participations_demanded_logic_presets["full_year"]
        }
      }

      assert_response :success
      assert_select ".liquid-sim-table tbody tr", minimum: 4

      post activity_participations_demanded_preview_organization_path, params: {
        organization: {
          activity_participations_demanded_logic: "{% if member.salary_basket %}0"
        }
      }

      assert_response :success
      assert_select ".liquid-preview-error"
    end

    travel_to "2030-01-01" do
      Current.reset
      login admins(:super)
      post activity_participations_demanded_preview_organization_path, params: {
        organization: {
          activity_participations_demanded_logic: Organization.activity_participations_demanded_logic_default
        }
      }

      assert_response :success
      assert_select ".liquid-preview-error", count: 0
      assert_select ".liquid-preview-empty"
    end
    Current.reset
  end

  test "absence edit shows default description, simulation table, and collapses advanced liquid unless custom" do
    travel_to "2024-06-01"
    Current.reset
    org(
      features: Current.org.features | [ :absence ],
      absences_included_logic: Organization.absences_included_logic_default)
    login admins(:super)

    get edit_organization_path(:absence)

    assert_response :success
    assert_select "#absences_included_logic .liquid-default-description"
    assert_select "#absences_included_logic .liquid-sim-table tbody tr", minimum: 4
    assert_select "#absences_included_logic details.liquid-advanced:not([open])"

    org(absences_included_logic: "{% if membership.started_fy_month > 4 %}0{% else %}{{ membership.full_year_absences_included }}{% endif %}")

    get edit_organization_path(:absence)

    assert_response :success
    assert_select "#absences_included_logic details.liquid-advanced[open]"
  end

  test "absences_included_preview simulates logic and handles blank or invalid liquid" do
    travel_to "2024-06-01"
    Current.reset
    login admins(:super)

    post absences_included_preview_organization_path, params: {
      organization: {
        absences_included_logic: Organization.absences_included_logic_default
      }
    }

    assert_response :success
    assert_select ".liquid-sim-table tbody tr", minimum: 4

    post absences_included_preview_organization_path, params: {
      organization: {
        absences_included_logic: ""
      }
    }

    assert_response :success
    assert_select ".liquid-preview-error"

    bomb = '{% assign a = "xxxxxxxxxx" %}{% for i in (1..30) %}{% assign a = a | append: a %}{% endfor %}{{ a }}'
    post absences_included_preview_organization_path, params: {
      organization: { absences_included_logic: bomb }
    }

    assert_response :success
    assert_select ".liquid-preview-error"
  end

  test "liquid codejar settings fields expose exact allowed variables" do
    org(features: %w[basket_price_extra activity absence])
    login admins(:super)

    get edit_organization_path(section: "basket_price_extra")
    assert_response :success

    Current.org.languages.each do |locale|
      assert_select "textarea[name='organization[basket_price_extra_label_#{locale}]'][data-mode='liquid'][data-code-editor-target='editor']" do |elements|
        assert_equal Organization::BasketPriceExtraFeature::LABEL_LIQUID_VARIABLES,
          JSON.parse(elements.first["data-liquid-variables"])
      end
      assert_select "textarea[name='organization[basket_price_extra_label_detail_#{locale}]'][data-mode='liquid'][data-code-editor-target='editor']" do |elements|
        assert_equal Organization::BasketPriceExtraFeature::LABEL_DETAIL_LIQUID_VARIABLES,
          JSON.parse(elements.first["data-liquid-variables"])
      end
    end
    assert_select "textarea[name='organization[basket_price_extra_dynamic_pricing]'][data-mode='liquid'][data-code-editor-target='editor']" do |elements|
      assert_equal Organization::BasketPriceExtraFeature::DYNAMIC_PRICING_LIQUID_VARIABLES,
        JSON.parse(elements.first["data-liquid-variables"])
    end

    get edit_organization_path(section: "activity")
    assert_response :success
    assert_select "textarea[name='organization[activity_participations_demanded_logic]'][data-mode='liquid'][data-code-editor-target='editor']" do |elements|
      assert_equal ActivityParticipationDemanded::LIQUID_VARIABLES,
        JSON.parse(elements.first["data-liquid-variables"])
    end

    get edit_organization_path(section: "absence")
    assert_response :success
    assert_select "textarea[name='organization[absences_included_logic]'][data-mode='liquid'][data-code-editor-target='editor']" do |elements|
      assert_equal AbsencesIncluded::LIQUID_VARIABLES,
        JSON.parse(elements.first["data-liquid-variables"])
    end
  end

  test "read-only admin cannot call liquid preview endpoints" do
    login admins(:external)

    [
      basket_price_extra_preview_organization_path,
      activity_participations_demanded_preview_organization_path,
      absences_included_preview_organization_path
    ].each do |path|
      post path, params: { organization: {} }
      assert_redirected_to root_path
      assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]
    end
  end

  test "read-only admin cannot edit or update organization settings" do
    login admins(:external)
    original_name = Current.org.name

    get edit_organization_path(section: "general")
    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]

    patch organization_path, params: {
      section: "general",
      organization: { name: "Tampered" }
    }
    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]
    assert_equal original_name, Current.org.reload.name

    patch organization_path, params: { organization: { name: "Tampered" } }
    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]
    assert_equal original_name, Current.org.reload.name
  end

  test "registration settings edit and update member_form_basket_quantity" do
    login admins(:super)

    get edit_organization_path(section: "registration")
    assert_response :success
    assert_select "input[type=checkbox][name='organization[member_form_basket_quantity]']"

    patch organization_path, params: {
      section: "registration",
      organization: { member_form_basket_quantity: "1" }
    }
    assert_redirected_to organization_path(anchor: "registration")
    assert Current.org.reload.member_form_basket_quantity?

    get organization_path
    assert_response :success
    assert_select "#registration tr[data-row='member_form_basket_quantity']"
  end
end
