# frozen_string_literal: true

require "test_helper"

class Liquid::VariableCatalogTest < ActiveSupport::TestCase
  test "exposes typed variables for every mail template title" do
    MailTemplate::TITLES.each do |title|
      catalog = Liquid::VariableCatalog.for_mail_template(title)
      assert_includes catalog.valid_paths, "organization.name", "Missing organization.name for #{title}"
      assert_includes catalog.valid_paths, "member.name", "Missing member.name for #{title}"
      assert_includes catalog.url_variables.map(&:path), "member.page_url", "Missing member.page_url for #{title}"
    end
  end

  test "separates output variables from boolean and collection tag variables" do
    catalog = Liquid::VariableCatalog.for_mail_template("invoice_created")

    output_paths = catalog.output_variables.map(&:path)
    tag_paths = catalog.tag_variables.map(&:path)

    assert_includes output_paths, "invoice.amount"
    assert_not_includes output_paths, "invoice.only_partially_paid"
    assert_includes tag_paths, "invoice.only_partially_paid"
    assert_not_includes output_paths, "invoice.object_type"
    assert_includes catalog.valid_paths, "invoice.object_type"

    nl_catalog = Liquid::VariableCatalog.for_newsletter_template
    editor_outputs = nl_catalog.to_editor_config[:outputVariables]
    assert_includes editor_outputs, "basket.description"
    assert_not_includes editor_outputs, "basket.contents"
    assert_not_includes editor_outputs, "basket.delivery"
    assert_not_includes editor_outputs, "member"
  end

  test "exposes collection item schemas for loop validation" do
    catalog = Liquid::VariableCatalog.for_mail_template("activity_participation_reminder")
    assert_includes catalog.collection_schemas["activity_participation.carpooling"], "member_name"
    assert_includes catalog.collection_schemas["activity_participation.carpooling"], "leaving_from_city"

    shifted_catalog = Liquid::VariableCatalog.for_mail_template("absence_baskets_shifted")
    assert_includes shifted_catalog.collection_schemas["basket_shifts"], "old_delivery_date"
    assert_includes shifted_catalog.collection_schemas["basket_shifts"], "new_delivery_date"
  end

  test "filters prompt variables by organization features while keeping drop paths valid" do
    org(features: [])
    catalog = Liquid::VariableCatalog.for_mail_template("member_activated")

    output_paths = catalog.output_variables.map(&:path)
    tag_paths = catalog.tag_variables.map(&:path)

    assert_not_includes output_paths, "member.absences_url"
    assert_not_includes output_paths, "member.activities_url"
    assert_not_includes tag_paths, "basket.contents"
    assert_includes output_paths, "member.page_url"
    # Feature-gated drop methods remain valid for typo checking so default templates
    # checking `{% if member.new_sepa_mandate_url %}` never trigger false positives.
    assert_includes catalog.valid_paths, "member.new_sepa_mandate_url"
    assert_includes catalog.valid_paths, "basket.shifted"
  end

  test "public newsletter block catalog only exposes public organization and today" do
    catalog = Liquid::VariableCatalog.for_newsletter_block(public_only: true)

    assert_equal %w[organization organization.email organization.name organization.phone organization.url today],
      catalog.valid_paths
  end

  test "data preview includes member on invoice_overdue_notice and basket_shifts on absence_baskets_shifted" do
    overdue_data = Liquid::DataPreview.for(mail_templates(:invoice_overdue_notice), random: 1)
    assert overdue_data.key?("member")
    assert overdue_data.key?("invoice")

    shifted_data = Liquid::DataPreview.for(mail_templates(:absence_baskets_shifted), random: 1)
    assert shifted_data.key?("basket_shifts")
    assert shifted_data["basket_shifts"].any?
  end
end
