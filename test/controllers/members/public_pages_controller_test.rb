# frozen_string_literal: true

require "test_helper"

class Members::PublicPagesControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "members.acme.test"
  end

  test "welcome and goodbye pages are accessible without authentication" do
    get members_public_page_path("welcome")
    assert_response :success
    assert_select "h1", /#{I18n.t("members.public_pages.welcome.title")}/

    get members_public_page_path("goodbye")
    assert_response :success
    assert_select "h1", /#{I18n.t("members.public_pages.goodbye.title")}/
  end

  test "welcome and goodbye pages redirect logged-in member to home" do
    login(members(:john))

    get members_public_page_path("welcome")
    assert_redirected_to members_member_path

    get members_public_page_path("goodbye")
    assert_redirected_to members_member_path
  end

  test "invalid page returns 404" do
    get "/invalid"

    assert_response :not_found
  end
end
