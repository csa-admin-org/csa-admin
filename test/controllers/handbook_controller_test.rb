# frozen_string_literal: true

require "test_helper"

class HandbookControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "admin.acme.test"
  end

  test "renders handbook page and respects admin locale" do
    admin = admins(:super)
    login admin

    get handbook_page_path(:getting_started)

    assert_response :success
    assert_select "h1.admin-page-title", text: "Getting Started"

    admin.update!(language: "fr")

    get handbook_page_path(:price_reductions)

    assert_response :success
    assert_select "h1.admin-page-title", text: I18n.t("features.price_reductions", locale: :fr)
  end

  test "mobile pages drawer exposes dialog semantics and aria states" do
    login admins(:super)

    get handbook_page_path(:getting_started)

    assert_response :success
    assert_select ".mobile-drawer.mobile-drawer-pages[data-controller='mobile-drawer']" do
      assert_select "button.mobile-drawer-pages-btn[type='button'][aria-expanded='false'][aria-controls='mobile-drawer-handbook-panel']"
      assert_select "button.mobile-drawer-btn", count: 0
      assert_select "#mobile-drawer-handbook-panel.mobile-drawer-panel[role='dialog'][aria-modal='true'][aria-labelledby='mobile-drawer-handbook-title'][tabindex='-1']" do
        assert_select "h3#mobile-drawer-handbook-title.admin-drawer-title"
        assert_select "button.admin-drawer-close[type='button']"
      end
    end
  end
end
