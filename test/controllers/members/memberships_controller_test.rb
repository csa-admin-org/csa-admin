# frozen_string_literal: true

require "test_helper"

class Members::MembershipsControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "members.acme.test"
    travel_to "2024-01-01"
    Current.reset
    org(
      membership_depot_update_allowed: true,
      basket_update_limit_in_days: 5)
  end

  test "edit cancel link returns to memberships" do
    membership = memberships(:jane)
    sign_in(membership.member)

    get edit_members_membership_path(membership)

    assert_response :success
    assert_select "a.cancel-link[href=?]", members_memberships_path
  end
end
