# frozen_string_literal: true

module OrganizationsHelper
  def feature?(feature)
    admin = current_admin if respond_to?(:current_admin)
    return if admin && feature.to_sym.in?(Organization.restricted_features) && !admin.ultra?

    Current.org.feature?(feature)
  end

  def fiscal_year_months_range
    Current.org.current_fiscal_year
      .range.minmax
      .map { |d| l(d, format: "%B") }
      .join(" – ")
  end

  def link_to_org_website(options = {})
    link_to Current.org.url.sub(/https?:\/\//, ""), Current.org.url, options
  end

  def org_logo_url
    if demo_screenshot?
      image_url("logo.png")
    elsif Current.org.logo.attached?
      Rails.application.routes.url_helpers.logo_url(Tenant.current, host: Rails.app.creds.option(:asset_host))
    else
      image_url("logo.png", host: Current.org.admin_url)
    end
  end

  def membership_renewed_attributes_collection
    col = [
      membership_renewed_attribute_item(:baskets_annual_price_change),
      membership_renewed_attribute_item(:basket_complements_annual_price_change)
    ]
    if feature?("absence")
      col << membership_renewed_attribute_item(:absences_included_annually)
    end
    if feature?("activity")
      col << membership_renewed_attribute_item(
        :activity_participations,
        label: membership_renewed_attribute_label(:activity_participations))
    end
    col
  end

  def membership_renewed_attribute_label(attribute)
    if attribute.to_s == "activity_participations"
      "#{activities_human_name} (#{t('active_admin.resource.form.full_year')})"
    else
      Membership.human_attribute_name(attribute)
    end
  end

  def org_languages_collection
    Organization.languages.map { |l| [ t("languages.#{l}"), l ] }.sort_by(&:first)
  end

  def billing_year_divisions_collection
    Organization.billing_year_divisions.map { |i|
      [
        I18n.t("billing.year_division.x#{i}"),
        i
      ]
    }
  end

  def sepa_creditor_identifier_placeholder
    case Current.org.country_code
    when "DE" then "DE98ZZZ09999999999"
    when "NL" then "NL00ZZZ123456780000"
    end
  end

  def basket_i18n_scopes_collection(locale)
    I18n.with_locale(locale) do
      Organization.basket_i18n_scopes.map { |s| [ I18n.t("baskets.#{s}.one"), s ]
      }.sort_by(&:first)
    end
  end

  private

  def demo_screenshot?
    Rails.env.development? &&
      Tenant.demo? &&
      respond_to?(:request) &&
      request.present? &&
      params[:screenshot] == "true"
  end

  def membership_renewed_attribute_item(attribute, label: nil)
    label ||= Membership.human_attribute_name(attribute)
    hint = t("formtastic.hints.membership_renewed_attributes.#{attribute}", default: nil)

    label_content = if hint
      content_tag(:span) do
        content_tag(:span, label) +
        content_tag(:span, hint, class: "is-block is-muted text-sm font-normal")
      end
    else
      label
    end

    [ label_content, attribute.to_s ]
  end
end
