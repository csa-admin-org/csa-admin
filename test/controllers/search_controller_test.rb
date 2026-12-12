# frozen_string_literal: true

require "test_helper"

class SearchControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "admin.acme.test"
  end

  test "redirects to login when not authenticated" do
    get search_path(q: "dupont")

    assert_response :redirect
    assert_redirected_to login_path
  end

  test "redirects to root with search param when accessed directly" do
    login(admins(:ultra))

    get search_path(q: "john")

    assert_response :redirect
    assert_redirected_to root_path(search: "john")
  end

  test "returns turbo-frame results without layout matching a member name" do
    login(admins(:ultra))
    SearchEntry.rebuild!

    get search_path(q: "john"), headers: { "Turbo-Frame" => "search-results" }

    assert_response :success
    assert_not_includes response.body, "<!DOCTYPE"
    assert_includes response.body, "turbo-frame"
    assert_includes response.body, member_path(members(:john))
    assert_select "#search-listbox[role=listbox][aria-label='#{I18n.t("search.results_label")}'][data-search-status]"
    assert_select "a.search-hit[role=option][aria-selected=false]"
  end

  test "returns no results message for unmatched query" do
    login(admins(:ultra))
    SearchEntry.rebuild!

    get search_path(q: "zzzznotfound"), headers: { "Turbo-Frame" => "search-results" }

    assert_response :success
    assert_select ".search-empty[data-search-status='#{I18n.t("search.no_results")}']"
    assert_includes response.body, I18n.t("search.no_results")
  end

  test "returns empty frame for short or blank query" do
    login(admins(:ultra))

    [ "a", "" ].each do |query|
      get search_path(q: query), headers: { "Turbo-Frame" => "search-results" }

      assert_response :success
      assert_not_includes response.body, I18n.t("search.no_results")
    end
  end

  test "returns setting card result for a core settings query" do
    login(admins(:ultra))

    get search_path(q: "registration"), headers: { "Turbo-Frame" => "search-results" }

    assert_response :success
    assert_includes response.body, organization_path(anchor: "registration")
  end

  test "settings card results appear after matching handbook results" do
    login(admins(:ultra))

    get search_path(q: "registration"), headers: { "Turbo-Frame" => "search-results" }

    assert_response :success
    assert_operator \
      response.body.index(handbook_page_path(:registration)),
      :<,
      response.body.index(organization_path(anchor: "registration"))
  end

  test "settings card results are reserved when indexed records fill the list" do
    login(admins(:ultra))
    SearchEntry.rebuild!

    get search_path(q: "invoice"), headers: { "Turbo-Frame" => "search-results" }

    assert_response :success
    assert_includes response.body, organization_path(anchor: "invoice")
  end

  test "returns setting card result for an inactive feature" do
    login(admins(:ultra))

    assert_not Current.org.feature?(:bidding_round)

    get search_path(q: "bidding"), headers: { "Turbo-Frame" => "search-results" }

    assert_response :success
    assert_includes response.body, organization_path(anchor: "bidding_round")
    assert_includes response.body, 'data-status="inactive"'
  end

  test "handbook results are capped at 3" do
    login(admins(:ultra))

    get search_path(q: "configuration"), headers: { "Turbo-Frame" => "search-results" }

    assert_response :success
    handbook_result_count = response.body.scan("book-open").size
    assert handbook_result_count <= 3,
      "Expected at most 3 handbook results, got #{handbook_result_count}"
  end
end
