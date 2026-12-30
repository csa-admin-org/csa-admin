# frozen_string_literal: true

require "test_helper"

class MembershipsHelperTest < ActionView::TestCase
  include TooltipHelper

  test "formula preview trigger is a named button with keyboard actions" do
    fragment = Nokogiri::HTML5.fragment(activity_participations_demanded_preview(2))
    label = Membership.human_attribute_name(:activity_participations_demanded)
    trigger = fragment.at_css("span.tooltip-trigger[role='button']")

    assert_equal "#{label}: 2", trigger["aria-label"]
    assert_equal label, trigger["data-preview-name"]
    assert_equal "false", trigger["aria-expanded"]
    assert_equal "tooltip-membership_activity_participations_demanded", trigger["aria-controls"]
    assert_includes trigger["data-action"], "keydown.enter->tooltip#toggle:prevent"
    assert_includes trigger["data-action"], "keydown.space->tooltip#toggle:prevent"
    assert_includes trigger["data-action"], "keydown.esc->tooltip#hide:prevent"

    input = fragment.at_css("input#membership_activity_participations_demanded")
    assert_equal "2", input["value"]
    assert input["disabled"]
    assert_equal "true", input["aria-hidden"]

    tooltip = fragment.at_css("#tooltip-membership_activity_participations_demanded[role='tooltip']")
    assert_includes tooltip.text, I18n.t("active_admin.resource.form.activity_participations_demanded_logic")
    assert_equal "Enter", tooltip.at_css("kbd[aria-label='Enter']")&.text
    assert_equal "Space", tooltip.at_css("kbd[aria-label='Space']")&.text
    assert_equal "Esc", tooltip.at_css("kbd[aria-label='Escape']")&.text
  end

  test "formula preview name omits a blank value and strips a trailing period" do
    blank = Nokogiri::HTML5.fragment(absences_included_preview("  "))
    label = Membership.human_attribute_name(:absences_included)
    assert_equal label, blank.at_css("span.tooltip-trigger")["aria-label"]

    sentence = I18n.t("active_admin.resource.form.basket_price_extra_dynamic_pricing")
    priced = Nokogiri::HTML5.fragment(basket_price_extra_preview("CHF 1.00"))
    assert_equal "#{sentence.delete_suffix(".")}: CHF 1.00", priced.at_css("span.tooltip-trigger")["aria-label"]
  end

  test "memberships_for_sidebar keeps association joins and distinct ids" do
    members(:jane).update!(city: "Lausanne")
    MembershipsBasketComplement.create!(
      membership: memberships(:jane),
      basket_complement: basket_complements(:eggs),
      quantity: 1,
      price: 6)

    relation = Membership
      .includes(:member, :price_reduction)
      .left_joins(:memberships_basket_complements)
      .where(members: { city: "Lausanne" })
      .joins(:member)
      .merge(Member.order_by_name)
      .limit(1)
      .distinct

    all = memberships_for_sidebar(relation)

    assert_equal [ memberships(:jane).id ], all.ids
    assert_equal memberships(:jane).price, all.sum(:price)
  end

  test "activity_participations_preview_from_waiting uses default start date and keeps explicit precedence" do
    travel_to "2024-02-15"

    membership = activity_participations_preview_from_waiting(
      waiting_delivery_cycle_id: delivery_cycles(:mondays).id)
    assert_equal Date.new(2024, 2, 15), membership.started_on
    assert_equal Date.new(2024, 12, 31), membership.ended_on

    explicit = activity_participations_preview_from_waiting(
      waiting_delivery_cycle_id: delivery_cycles(:mondays).id,
      waiting_membership_started_on: "2024-04-01")
    assert_equal Date.new(2024, 4, 1), explicit.started_on
    assert_equal Date.new(2024, 12, 31), explicit.ended_on

    travel_to "2024-12-30"
    Current.reset

    future_fy = activity_participations_preview_from_waiting(
      waiting_delivery_cycle_id: delivery_cycles(:mondays).id)
    assert_equal Date.new(2025, 1, 1), future_fy.started_on
    assert_equal Date.new(2025, 12, 31), future_fy.ended_on
  end
end
