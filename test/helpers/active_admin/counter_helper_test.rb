# frozen_string_literal: true

require "test_helper"

class ActiveAdmin::CounterHelperTest < ActionView::TestCase
  include ActiveAdmin::CounterHelper

  test "prints zero instead of a dash" do
    html = counter_tag("Trial", 0)

    assert_includes html, ">0<"
    assert_not_includes html, "–"
    assert_not_includes html, "count-zero"
  end

  test "prints a positive count" do
    html = counter_tag("Active", 26)

    assert_includes html, ">26<"
  end

  test "prints zero for percentage and currency types" do
    pct_html = counter_tag("Pledged", 0, type: :percentage)
    assert_includes pct_html, ">0.00%<"
    assert_not_includes pct_html, "–"

    cur_html = counter_tag("Total", 0, type: :currency)
    assert_includes cur_html, "0<"
    assert_not_includes cur_html, "–"
  end
end
