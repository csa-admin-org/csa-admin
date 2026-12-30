# frozen_string_literal: true

require "test_helper"

class Members::BasketsControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "members.acme.test"
    travel_to "2024-01-01"
    org(
      membership_depot_update_allowed: true,
      membership_complements_update_allowed: true,
      basket_update_limit_in_days: 5)
  end

  test "update redirects when no complements and single depot" do
    org(
      membership_depot_update_allowed: true,
      membership_complements_update_allowed: true)

    basket = memberships(:jane).baskets.first
    # Remove all complements from the delivery
    basket.delivery.basket_complements.clear
    # Hide all depots except the current one
    Depot.where.not(id: basket.depot_id).update_all(visible: false)

    login(members(:jane))

    # The basket should no longer be editable
    assert_not basket.can_member_update?

    get edit_members_basket_path(basket)
    assert_redirected_to members_deliveries_path

    patch members_basket_path(basket)
    assert_redirected_to members_deliveries_path
  end

  test "update depot and basket complements creates BasketOverride" do
    membership = memberships(:jane)
    basket = membership.baskets.first
    bread_bbc = basket.baskets_basket_complements.find_by!(basket_complement_id: bread_id)

    login(members(:jane))

    get edit_members_basket_path(basket)
    assert_response :success
    assert_select ".depot-fields label .choice-icon", count: 0
    assert_select ".depot-fields .choice-icon a[rel='noopener noreferrer']"
    assert_select "input[value=?]", bread_id.to_s
    assert_select "input[value=?]", eggs_id.to_s
    assert_select "input[value=?]", cheese_id.to_s, count: 0

    assert_changes -> { basket.reload.depot_id }, to: home_id do
      assert_changes -> { basket.reload.complement_ids }, to: [ bread_id, eggs_id ] do
        patch members_basket_path(basket), params: {
          basket: {
            depot_id: home_id,
            baskets_basket_complements_attributes: {
              "0" => { id: bread_bbc.id, basket_complement_id: bread_id, quantity: 2 },
              "1" => { basket_complement_id: eggs_id, quantity: 1 }
            }
          }
        }
      end
    end

    assert_redirected_to members_deliveries_path
    assert_equal 2, basket.baskets_basket_complements.find_by!(basket_complement_id: bread_id).quantity

    override = BasketOverride.find_by(membership: membership, delivery: basket.delivery)
    assert_not_nil override
    assert_equal home_id, override.diff["depot_id"]
    assert_not_nil override.diff["complements"]
    assert_not_nil override.session
    assert_equal members(:jane), override.session.member
  end

  test "deliveries hides edit link when basket update is not allowed" do
    org(
      membership_depot_update_allowed: false,
      membership_complements_update_allowed: false)
    basket = memberships(:john).baskets.first

    login(members(:john))
    get members_deliveries_path

    assert_response :success
    assert_select "#basket_#{basket.id} a[href='#{edit_members_basket_path(basket)}']", count: 0
  end

  test "update requires authentication" do
    basket = memberships(:jane).baskets.first

    patch members_basket_path(basket)

    assert_redirected_to members_login_path
  end

  test "update cannot access another member's basket" do
    basket = memberships(:jane).baskets.first

    login(members(:john))

    patch members_basket_path(basket), params: {
      basket: { depot_id: home_id }
    }

    assert_response :not_found
  end

  test "update rejects a depot not linked to the membership delivery cycle" do
    depots(:farm).update!(delivery_cycles: [ delivery_cycles(:mondays) ])
    basket = memberships(:jane).baskets.first
    login(members(:jane))

    error = assert_raises(RuntimeError) do
      patch members_basket_path(basket), params: {
        basket: { depot_id: farm_id }
      }
    end
    assert_equal "update not allowed", error.message
    assert_equal bakery_id, basket.reload.depot_id
  end

  test "edit and update cap complement quantities at 9 while allowing existing quantities above 9 to be kept or lowered" do
    basket = memberships(:jane).baskets.first
    bread_bbc = basket.baskets_basket_complements.find_by!(basket_complement_id: bread_id)
    login(members(:jane))

    get edit_members_basket_path(basket)
    assert_response :success
    assert_select "input[name='basket[baskets_basket_complements_attributes][0][quantity]'][min='0'][max='9']"

    patch members_basket_path(basket), params: {
      basket: {
        depot_id: basket.depot_id,
        baskets_basket_complements_attributes: {
          "0" => { id: bread_bbc.id, basket_complement_id: bread_id, quantity: 10 }
        }
      }
    }
    assert_response :unprocessable_entity
    assert_select ".quantity .error", text: /less than or equal to 9/
    assert_equal 1, bread_bbc.reload.quantity

    # Existing quantity above 9 (set by admin) stays allowed and editable downward, not upward
    bread_bbc.update!(quantity: 12)

    get edit_members_basket_path(basket)
    assert_response :success
    assert_select "input[name='basket[baskets_basket_complements_attributes][0][quantity]'][min='0'][max='12'][value='12']"

    patch members_basket_path(basket), params: {
      basket: {
        depot_id: basket.depot_id,
        baskets_basket_complements_attributes: {
          "0" => { id: bread_bbc.id, basket_complement_id: bread_id, quantity: 13 }
        }
      }
    }
    assert_response :unprocessable_entity
    assert_select ".quantity .error", text: /less than or equal to 12/
    assert_equal 12, bread_bbc.reload.quantity

    patch members_basket_path(basket), params: {
      basket: {
        depot_id: home_id,
        baskets_basket_complements_attributes: {
          "0" => { id: bread_bbc.id, basket_complement_id: bread_id, quantity: 12 }
        }
      }
    }
    assert_redirected_to members_deliveries_path
    assert_equal home_id, basket.reload.depot_id
    assert_equal 12, bread_bbc.reload.quantity
  end

  test "update rejects fractional 0.5 complement without destroying it and handles mixed zero + over-cap 422" do
    basket = memberships(:jane).baskets.first
    bread_bbc = basket.baskets_basket_complements.find_by!(basket_complement_id: bread_id)
    login(members(:jane))

    # "0.5" is rejected as non-integer and does not destroy the existing complement
    patch members_basket_path(basket), params: {
      basket: {
        depot_id: basket.depot_id,
        baskets_basket_complements_attributes: {
          "0" => { id: bread_bbc.id, basket_complement_id: bread_id, quantity: "0.5" }
        }
      }
    }
    assert_response :unprocessable_entity
    assert_select ".quantity .error", text: /must be an integer/
    assert_select "input[name='basket[baskets_basket_complements_attributes][0][quantity]'][value='0.5']"
    assert_equal 1, bread_bbc.reload.quantity

    # Zeroing one complement while another exceeds the cap renders 422 cleanly without persisting either change
    patch members_basket_path(basket), params: {
      basket: {
        depot_id: basket.depot_id,
        baskets_basket_complements_attributes: {
          "0" => { id: bread_bbc.id, basket_complement_id: bread_id, quantity: "0" },
          "1" => { basket_complement_id: eggs_id, quantity: "10" }
        }
      }
    }
    assert_response :unprocessable_entity
    assert_select ".quantity .error", text: /less than or equal to 9/
    assert_select "input[name='basket[baskets_basket_complements_attributes][0][quantity]']", count: 1
    assert_select "input[name='basket[baskets_basket_complements_attributes][1][quantity]'][value='10']", count: 1
    assert_equal 1, bread_bbc.reload.quantity
    assert_nil basket.reload.baskets_basket_complements.find_by(basket_complement_id: eggs_id)
  end
end
