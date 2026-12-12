# frozen_string_literal: true

require "test_helper"

class AdminMobileLayoutTest < ActionDispatch::IntegrationTest
  setup do
    travel_to "2024-04-01"
    host! "admin.acme.test"
    login admins(:super)
  end

  test "index pages render an inline mobile filters button instead of a floating FAB" do
    get members_path

    assert_response :success
    assert_select ".mobile-drawer-filters button.mobile-drawer-filters-btn[type='button']", count: 1
    assert_select ".mobile-drawer-filters .mobile-drawer-btn", count: 0
    assert_select ".mobile-drawer-filters-btn.is-active", count: 0
    assert_select ".mobile-drawer-filters-btn .scopes-count", count: 0
  end

  test "inline mobile filters button highlights and shows active filter count" do
    get members_path(q: { name_cont: "john", id_eq: "" })

    assert_response :success
    assert_select ".mobile-drawer-filters-btn.is-active", count: 1
    assert_select ".mobile-drawer-filters-btn .scopes-count", text: "1"
  end

  test "mobile filters drawer does not repeat the sidebar heading" do
    get members_path

    assert_response :success
    assert_select "#filters_sidebar_section > h3.filters-form-title",
      text: I18n.t("active_admin.sidebars.filters"),
      count: 1
    assert_select "#mobile-drawer-filters-panel h3.admin-drawer-title",
      text: I18n.t("active_admin.sidebars.filters"),
      count: 1
    assert_select "#mobile-drawer-filters-panel .filters-form-title", count: 0

    css = Rails.root.join("app/assets/stylesheets/admin/mobile_drawer.css").read
    assert_match(
      /\.mobile-drawer-panel \.filters-form-title\s*\{\s*display:\s*none;\s*\}/,
      css
    )
  end

  test "index tables mark secondary columns for narrow viewports while keeping key columns visible" do
    get members_path

    assert_response :success
    assert_select "#index_table_members th.col-secondary[data-column='id']", count: 1
    assert_select "#index_table_members th[data-column='name']:not(.col-secondary)", count: 1
    assert_select "#index_table_members th[data-column='state']:not(.col-secondary)", count: 1

    get invoices_path

    assert_response :success
    assert_select "#index_table_invoices th.col-secondary[data-column='id']", count: 1
    assert_select "#index_table_invoices th.col-secondary[data-column='paid_amount']", count: 1
    assert_select "#index_table_invoices th[data-column='member']:not(.col-secondary)", count: 1
    assert_select "#index_table_invoices th[data-column='amount']:not(.col-secondary)", count: 1
    assert_select "#index_table_invoices th[data-column='state']:not(.col-secondary)", count: 1

    get shop_orders_path

    assert_response :success
    assert_select "#index_table_shop_orders th.col-secondary[data-column='id']", count: 1
    assert_select "#index_table_shop_orders th.col-secondary[data-column='created_at']", count: 1
    assert_select "#index_table_shop_orders th[data-column='member']:not(.col-secondary)", count: 1
    assert_select "#index_table_shop_orders th[data-column='amount']:not(.col-secondary)", count: 1
    assert_select "#index_table_shop_orders th[data-column='state']:not(.col-secondary)", count: 1
  end

  test "dashboard delivery tables use dedicated basket size widths and auto-sized complements table" do
    get root_path

    assert_response :success
    assert_select ".delivery-basket-counts table.delivery-baskets:not(.delivery-summary):not(.delivery-totals) th.col-basket-sizes", count: 1
    assert_select ".delivery-basket-counts table.delivery-baskets.delivery-totals td.col-basket-sizes", count: 1
    assert_select ".delivery-basket-counts table.table-auto.delivery-complements", count: 1
  end
end
