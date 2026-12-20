# frozen_string_literal: true

require "test_helper"

class ActiveAdmin::LiquidSettingsHelperTest < ActionView::TestCase
  include ActiveAdmin::LiquidSettingsHelper

  test "liquid_code_editor_data builds data attributes with allowed variables" do
    data = liquid_code_editor_data(%w[extra full_year_price], liquid_logic_target: "textarea")

    assert_equal "liquid", data[:mode]
    assert_equal "editor", data[:code_editor_target]
    assert_equal '["extra","full_year_price"]', data[:liquid_variables]
    assert_equal "textarea", data[:liquid_logic_target]
  end

  test "activity demanded logic liquid variables match drop invokable methods" do
    drop_vars =
      (ActivityParticipationDemanded::MemberDrop.invokable_methods - Liquid::Drop.invokable_methods).map { |m| "member.#{m}" } +
      (ActivityParticipationDemanded::MembershipDrop.invokable_methods - Liquid::Drop.invokable_methods).map { |m| "membership.#{m}" } +
      [ "full_year_max_deliveries" ]

    assert_equal drop_vars.sort, ActivityParticipationDemanded::LIQUID_VARIABLES.sort
  end

  test "absences included logic liquid variables match drop invokable methods" do
    drop_vars = (AbsencesIncluded::MembershipDrop.invokable_methods - Liquid::Drop.invokable_methods).map { |m| "membership.#{m}" }

    assert_equal drop_vars.sort, AbsencesIncluded::LIQUID_VARIABLES.sort
  end

  test "basket price extra dynamic pricing liquid variables match render context keys" do
    context = Current.org.basket_price_extra_dynamic_pricing_context(
      extra: 1.0,
      basket_size_price: 20.0,
      basket_size_id: 1,
      complements_price: 0.0,
      deliveries_count: 40)

    assert_equal context.keys.sort, Organization::BasketPriceExtraFeature::DYNAMIC_PRICING_LIQUID_VARIABLES.sort
  end
end
