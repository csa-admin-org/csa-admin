# frozen_string_literal: true

require "test_helper"

class HandbookSearchControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "admin.acme.test"
  end

  # -- Authentication --

  test "redirects to login when not authenticated" do
    get handbook_search_path(q: "billing")

    assert_response :redirect
    assert_redirected_to login_path
  end

  test "redirects to handbook page for non-turbo-frame requests" do
    login(admins(:ultra))

    get handbook_search_path(q: "billing", page: "deliveries")

    assert_response :redirect
    assert_redirected_to handbook_page_path(:deliveries)
  end

  test "redirects to getting_started when no page param and non-turbo-frame" do
    login(admins(:ultra))

    get handbook_search_path(q: "billing")

    assert_response :redirect
    assert_redirected_to handbook_page_path(:getting_started)
  end

  test "returns turbo-frame results without layout, with snippets and highlight param" do
    login(admins(:ultra))

    get handbook_search_path(q: "ebics"), headers: { "Turbo-Frame" => "handbook-sidebar-results" }

    assert_response :success
    assert_not_includes response.body, "<!DOCTYPE"
    assert_includes response.body, "turbo-frame"
    assert_includes response.body, 'id="handbook-sidebar-results"'
    assert_includes response.body, handbook_page_path(:billing)
    assert_includes response.body, "<mark>"
    assert_includes response.body, "highlight=ebics"
  end

  test "returns no results message for unmatched query" do
    login(admins(:ultra))

    get handbook_search_path(q: "xyznonexistent"), headers: { "Turbo-Frame" => "handbook-sidebar-results" }

    assert_response :success
    assert_includes response.body, I18n.t("active_admin.shared.sidebar_section.no_handbook_results")
  end

  test "returns empty frame for short or blank query" do
    login(admins(:ultra))

    [ "", "ab" ].each do |query|
      get handbook_search_path(q: query), headers: { "Turbo-Frame" => "handbook-sidebar-results" }

      assert_response :success
      assert_not_includes response.body, I18n.t("active_admin.shared.sidebar_section.no_handbook_results")
      assert_includes response.body, 'id="handbook-sidebar-results"'
    end
  end
end
