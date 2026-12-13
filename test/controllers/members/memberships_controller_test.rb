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

  test "update rejects a depot not linked to the membership delivery cycle" do
    depots(:farm).update!(delivery_cycles: [ delivery_cycles(:mondays) ])
    membership = memberships(:jane)
    assert_equal thursdays_id, membership.delivery_cycle_id
    sign_in(membership.member)

    get edit_members_membership_path(membership)
    assert_response :success
    assert_select "input[name='membership[depot_id]'][value='#{farm_id}']", count: 0
    assert_select "input[name='membership[depot_id]'][value='#{home_id}']"

    error = assert_raises(RuntimeError) do
      patch "/memberships/#{membership.id}", params: {
        membership: { depot_id: farm_id }
      }
    end
    assert_equal "update not allowed", error.message
    assert_equal bakery_id, membership.reload.depot_id
  end
end
