# frozen_string_literal: true

require "test_helper"

class ActiveAdmin::SidebarHelperTest < ActionView::TestCase
  include ActiveAdmin::SidebarHelper

  test "active_filters_count returns 0 when q is missing or blank" do
    controller.params = ActionController::Parameters.new
    assert_equal 0, active_filters_count

    controller.params = ActionController::Parameters.new(q: { name_cont: "", tags_in: [ "", "" ] })
    assert_equal 0, active_filters_count
  end

  test "active_filters_count counts active filters and collapses range pairs" do
    controller.params = ActionController::Parameters.new(
      q: {
        name_cont: "alice",
        date_gteq: "2024-01-01",
        date_lteq: "2024-12-31",
        city_eq: ""
      })

    assert_equal 2, active_filters_count
  end

  test "active_filters_count counts a half-open range filter as one" do
    controller.params = ActionController::Parameters.new(q: { date_gteq: "2024-01-01", date_lteq: "" })

    assert_equal 1, active_filters_count
  end
end
