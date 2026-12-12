# frozen_string_literal: true

require "test_helper"

class AnalyticsControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "admin.acme.test"
  end

  def headline_counter(title)
    css_select(".count").find { |count|
      count.css(".count-title").text == title
    }
  end

  def headline_values(title)
    JSON.parse(headline_counter(title).css("[data-analytics--headlines-target=value]").first["data-values"])
  end

  def chart_config
    JSON.parse(css_select("[data-analytics--chart-config-value]").first["data-analytics--chart-config-value"])
  end

  test "redirects to the memberships page" do
    travel_to "2025-01-15"
    login admins(:super)

    get analytics_path

    assert_redirected_to analytics_page_path(:memberships)
  end

  test "redirects unknown pages to memberships" do
    travel_to "2025-01-15"
    login admins(:super)

    get "/analytics/unknown"

    assert_redirected_to analytics_page_path(:memberships)
  end

  test "renders all analytics tabs" do
    travel_to "2025-01-15"
    create_shop_order.invoice!
    create_basket_content(unit: "pc", unit_price: 2)
    login admins(:super)

    %i[memberships billing absences activities shop basket_content].each do |tab|
      get analytics_page_path(tab)

      assert_response :success
      assert_select "[data-controller='analytics--chart']", minimum: 1
    end
  end

  test "keeps renewal closed-only and serializes YTD time to pay" do
    travel_to "2025-01-15"
    invoice = create_other_invoice(
      member: members(:jane),
      date: Date.new(2025, 1, 2),
      sent_at: Time.zone.parse("2025-01-02 09:00"),
      amount: 40)
    create_payment(
      member: members(:jane),
      invoice: invoice,
      amount: 40,
      date: Date.new(2025, 1, 10))
    login admins(:super)

    get analytics_page_path(:memberships)
    renewal_values = headline_values(I18n.t("analytics.metrics.renewal_rate"))
    assert_nil renewal_values.last

    get analytics_page_path(:billing)
    time_to_pay_values = headline_values(I18n.t("analytics.metrics.time_to_pay_median"))
    assert_equal I18n.t("analytics.metrics.days", count: 8), time_to_pay_values.last

    assert_select "[data-analytics--headlines-years-value*='(#{I18n.t("analytics.in_progress")})']"

    config = chart_config
    labels = config.dig("data", "labels")
    assert_equal labels.length - 1, config.dig("options", "openYearIndex")
    assert_equal "2025", labels.last
  end

  test "redirects to billing when there are no memberships" do
    travel_to "2025-01-15"
    login admins(:super)

    Membership.stub(:exists?, false) do
      get analytics_path

      assert_redirected_to analytics_page_path(:billing)
    end
  end

  test "hides memberships from the sidebar when there are none" do
    travel_to "2025-01-15"
    login admins(:super)

    Membership.stub(:exists?, false) do
      get analytics_page_path(:billing)

      assert_response :success
      assert_select "a[href='#{analytics_page_path(:memberships)}']", count: 0
      assert_select "a[href='#{analytics_page_path(:absences)}']"
      assert_select "a[href='#{analytics_page_path(:activities)}']"
    end
  end

  test "header includes the analytics icon for any admin" do
    travel_to "2025-01-15"
    login admins(:external)

    get memberships_path

    assert_response :success
    assert_select "a[href='#{analytics_path}'][title='#{I18n.t("active_admin.site_header.analytics")}'][data-turbo-prefetch=false]"
    assert_select "a[href='#{support_tickets_path}'][title='#{I18n.t("active_admin.site_header.support")}'][data-turbo-prefetch=false]"
  end

  test "mobile pages drawer exposes dialog semantics and aria states" do
    travel_to "2025-01-15"
    login admins(:super)

    get analytics_page_path(:memberships)

    assert_response :success
    assert_select ".mobile-drawer.mobile-drawer-pages[data-controller='mobile-drawer']" do
      assert_select "button.mobile-drawer-pages-btn[type='button'][aria-expanded='false'][aria-controls='mobile-drawer-analytics-panel']"
      assert_select "button.mobile-drawer-btn", count: 0
      assert_select "#mobile-drawer-analytics-panel.mobile-drawer-panel[role='dialog'][aria-modal='true'][aria-labelledby='mobile-drawer-analytics-title'][tabindex='-1']" do
        assert_select "h3#mobile-drawer-analytics-title.admin-drawer-title"
        assert_select "button.admin-drawer-close[type='button']"
      end
    end
  end
end
