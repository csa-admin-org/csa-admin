# frozen_string_literal: true

require "test_helper"

class Members::MembershipRenewalsControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "members.acme.test"
    travel_to "2024-11-01"
  end

  test "GET late opened renewal is allowed before the new FY has past deliveries" do
    memberships(:jane).update_column(:renewal_opened_at, Time.current)
    login(members(:jane))
    travel_to "2025-01-05"
    Current.reset

    get members_renew_membership_path

    assert_response :success
  end

  test "POST late opened renewal creates the next membership before deliveries start" do
    memberships(:jane).update_column(:renewal_opened_at, Time.current)
    login(members(:jane))
    travel_to "2025-01-05"
    Current.reset

    assert_difference -> { Membership.count }, 1 do
      post members_membership_renewal_path, params: {
        membership: { renewal_decision: "renew" }
      }
    end

    assert_redirected_to members_memberships_path
    membership = memberships(:jane).reload
    assert membership.renewed?
    assert_equal "2025-01-01", membership.renewed_membership.started_on.to_s
    assert_equal "2025-12-31", membership.renewed_membership.ended_on.to_s
  end

  test "GET past-year opened renewal redirects after the new FY has past deliveries" do
    memberships(:jane).update_column(:renewal_opened_at, Time.current)
    login(members(:jane))
    travel_to "2025-04-11"
    Current.reset

    get members_renew_membership_path

    assert_redirected_to members_memberships_path
  end

  test "POST past-year opened renewal redirects and creates nothing after deliveries started" do
    memberships(:jane).update_column(:renewal_opened_at, Time.current)
    login(members(:jane))
    travel_to "2025-04-11"
    Current.reset

    assert_no_difference -> { Membership.count } do
      post members_membership_renewal_path, params: {
        membership: { renewal_decision: "renew" }
      }
    end

    assert_redirected_to members_memberships_path
    membership = memberships(:jane).reload
    assert membership.renewal_opened?
    assert_not membership.renewed?
  end

  test "renewal form omits a current cycle with no deliveries in the renewal year and preselects a valid one" do
    empty_cycle = create_delivery_cycle_without_renewal_year_deliveries
    membership = memberships(:jane)
    membership.update!(delivery_cycle: empty_cycle)
    membership.update_column(:renewal_opened_at, Time.current)
    login(members(:jane))

    get members_renew_membership_path

    assert_response :success
    assert_select "input[type=radio][name='membership[delivery_cycle_id]'][value=?]",
      empty_cycle.id, count: 0
    selected = css_select("input[type=radio][name='membership[delivery_cycle_id]'][checked=checked]").first
    assert selected
    selected_id = selected["value"].to_i
    assert_not_equal empty_cycle.id, selected_id
    assert DeliveryCycle.find(selected_id).deliveries_count_for(membership.fy_year + 1).positive?
  end

  test "renewal succeeds when the form preselects a cycle with deliveries in the renewal year" do
    empty_cycle = create_delivery_cycle_without_renewal_year_deliveries
    membership = memberships(:jane)
    membership.update!(delivery_cycle: empty_cycle)
    membership.update_column(:renewal_opened_at, Time.current)
    login(members(:jane))

    get members_renew_membership_path
    selected = css_select("input[type=radio][name='membership[delivery_cycle_id]'][checked=checked]").first
    selected_id = selected["value"]

    assert_difference -> { Membership.count }, 1 do
      post members_membership_renewal_path, params: {
        membership: {
          renewal_decision: "renew",
          delivery_cycle_id: selected_id
        }
      }
    end

    assert_redirected_to members_memberships_path
    membership.reload
    assert membership.renewed?
    assert_equal selected_id.to_i, membership.renewed_membership.delivery_cycle_id
    assert membership.renewed_membership.baskets.any?
  end

  test "GET past-year opened renewal redirects inactive members to re-register after deliveries started" do
    travel_to "2024-01-01"
    membership = create_membership(
      member: members(:mary),
      started_on: "2023-01-01",
      ended_on: "2023-12-31")
    membership.update_columns(renew: true, renewal_opened_at: Time.current)
    travel_to "2024-10-02"
    Current.reset
    login(members(:mary).reload)

    get members_renew_membership_path

    assert_redirected_to new_members_member_path
  end

  test "GET renewal returns 404 when renewal is not opened" do
    login(members(:jane))

    get members_renew_membership_path

    assert_response :not_found
  end

  test "POST renewal rejects a delivery cycle not linked to the chosen depot" do
    depots(:farm).update!(delivery_cycles: [ delivery_cycles(:mondays) ])
    depots(:bakery).update!(delivery_cycles: [ delivery_cycles(:thursdays), delivery_cycles(:all) ])
    Current.reset
    membership = memberships(:jane)
    membership.update_column(:renewal_opened_at, Time.current)
    login(members(:jane))

    assert_no_difference -> { Membership.count } do
      post members_membership_renewal_path, params: {
        membership: {
          renewal_decision: "renew",
          depot_id: farm_id,
          delivery_cycle_id: thursdays_id
        }
      }
    end

    assert_response :unprocessable_entity
    assert_select ".membership_delivery_cycle_id .error",
      text: /is not available for the selected depot/
    assert_select "input[type=radio][name='membership[delivery_cycle_id]'][value='#{mondays_id}']:not([disabled])"
    assert_select "input[type=radio][name='membership[delivery_cycle_id]'][value='#{thursdays_id}'][disabled]"
    assert_not membership.reload.renewed?
  end

  test "POST renewal allows keeping an existing admin-assigned delivery cycle on the same depot" do
    admin_cycle = create_delivery_cycle(
      names: { en: "Special" },
      wdays: [ 1 ],
      depots: [ depots(:home) ])
    membership = memberships(:jane)
    membership.update!(delivery_cycle: admin_cycle)
    membership.update_column(:renewal_opened_at, Time.current)
    login(members(:jane))

    assert_not_includes membership.depot.delivery_cycle_ids, admin_cycle.id

    assert_difference -> { Membership.count }, 1 do
      post members_membership_renewal_path, params: {
        membership: {
          renewal_decision: "renew",
          depot_id: membership.depot_id,
          delivery_cycle_id: admin_cycle.id
        }
      }
    end

    assert_redirected_to members_memberships_path
    assert_equal admin_cycle.id, membership.reload.renewed_membership.delivery_cycle_id
  end

  test "POST renewal switches to the new depot cycle when delivery cycles are not visible on the form" do
    depots(:farm).update!(delivery_cycles: [ delivery_cycles(:mondays) ])
    depots(:bakery).update!(delivery_cycles: [ delivery_cycles(:thursdays) ])
    depots(:home).update!(delivery_cycles: [ delivery_cycles(:all) ])
    Current.reset
    assert_not DeliveryCycle.visible?

    membership = memberships(:jane)
    membership.update_column(:renewal_opened_at, Time.current)
    login(members(:jane))

    assert_difference -> { Membership.count }, 1 do
      post members_membership_renewal_path, params: {
        membership: {
          renewal_decision: "renew",
          depot_id: farm_id
        }
      }
    end

    assert_redirected_to members_memberships_path
    renewed = membership.reload.renewed_membership
    assert_equal farm_id, renewed.depot_id
    assert_equal mondays_id, renewed.delivery_cycle_id
  end

  test "POST renewal ignores depot and delivery cycle params when depot updates are disabled" do
    org(membership_renewal_depot_update: false)
    membership = memberships(:jane)
    membership.update_column(:renewal_opened_at, Time.current)
    login(members(:jane))

    assert_difference -> { Membership.count }, 1 do
      post members_membership_renewal_path, params: {
        membership: {
          renewal_decision: "renew",
          depot_id: farm_id,
          delivery_cycle_id: mondays_id
        }
      }
    end

    assert_redirected_to members_memberships_path
    renewed = membership.reload.renewed_membership
    assert_equal membership.depot_id, renewed.depot_id
    assert_equal membership.delivery_cycle_id, renewed.delivery_cycle_id
  end

  test "GET and POST renewal cap complement quantities at 9 while preserving carried-over quantities above 9" do
    membership = memberships(:jane)
    membership.update_column(:renewal_opened_at, Time.current)
    login(members(:jane))

    get new_members_membership_renewal_path(decision: "renew")
    assert_response :success
    assert_select "input[name='membership[memberships_basket_complements_attributes][0][quantity]'][min='0'][max='9']"

    assert_no_difference -> { Membership.count } do
      post members_membership_renewal_path, params: {
        membership: {
          renewal_decision: "renew",
          basket_size_id: membership.basket_size_id,
          depot_id: membership.depot_id,
          delivery_cycle_id: membership.delivery_cycle_id,
          memberships_basket_complements_attributes: {
            "0" => { basket_complement_id: bread_id, quantity: 10 }
          }
        }
      }
    end
    assert_response :unprocessable_entity
    assert_select ".quantity .error", text: /less than or equal to 9/

    # Carried-over complement above 9 (set by admin) can be kept or lowered, not raised
    bread_mbc = membership.memberships_basket_complements.find_by!(basket_complement_id: bread_id)
    bread_mbc.update!(quantity: 12)

    get new_members_membership_renewal_path(decision: "renew")
    assert_response :success
    assert_select "input[name='membership[memberships_basket_complements_attributes][0][quantity]'][min='0'][max='12'][value='12']"

    assert_no_difference -> { Membership.count } do
      post members_membership_renewal_path, params: {
        membership: {
          renewal_decision: "renew",
          basket_size_id: membership.basket_size_id,
          depot_id: membership.depot_id,
          delivery_cycle_id: membership.delivery_cycle_id,
          memberships_basket_complements_attributes: {
            "0" => { basket_complement_id: bread_id, quantity: 13 }
          }
        }
      }
    end
    assert_response :unprocessable_entity
    assert_select ".quantity .error", text: /less than or equal to 12/

    assert_difference -> { Membership.count }, 1 do
      post members_membership_renewal_path, params: {
        membership: {
          renewal_decision: "renew",
          basket_size_id: membership.basket_size_id,
          depot_id: membership.depot_id,
          delivery_cycle_id: membership.delivery_cycle_id,
          memberships_basket_complements_attributes: {
            "0" => { basket_complement_id: bread_id, quantity: 12 }
          }
        }
      }
    end
    assert_redirected_to members_memberships_path
    renewed = membership.reload.renewed_membership
    assert_equal 12, renewed.memberships_basket_complements.find_by!(basket_complement_id: bread_id).quantity
  end

  test "renewal hides and ignores basket_quantity when setting is off and current quantity is 1" do
    org(member_form_basket_quantity: false)
    membership = memberships(:jane)
    membership.update_column(:renewal_opened_at, Time.current)
    login(members(:jane))

    get new_members_membership_renewal_path(decision: "renew")
    assert_response :success
    assert_select "input[name='membership[basket_quantity]']", count: 0

    get members_renew_membership_path, params: {
      membership: {
        renewal_decision: "renew",
        renewal_note: "",
        basket_size_id: small_id,
        basket_quantity: 3,
        depot_id: farm_id,
        delivery_cycle_id: mondays_id
      }
    }
    assert_response :success
    assert_select "turbo-frame#pricing .pricing-amount", text: /100\.00/

    assert_difference -> { Membership.count }, 1 do
      post members_membership_renewal_path, params: {
        membership: {
          renewal_decision: "renew",
          basket_size_id: membership.basket_size_id,
          basket_quantity: 3,
          depot_id: membership.depot_id,
          delivery_cycle_id: membership.delivery_cycle_id
        }
      }
    end
    assert_redirected_to members_memberships_path
    assert_equal 1, membership.reload.renewed_membership.basket_quantity
  end

  test "renewal shows and validates basket_quantity when setting is on, updates pricing, activities, and price reduction cap" do
    org(
      member_form_basket_quantity: true,
      features: Current.org.features | %w[activity price_reductions],
      membership_renewed_attributes: %w[baskets_annual_price_change activity_participations])
    basket_sizes(:small).update!(activity_participations_demanded_annually: 2)
    reduction = PriceReduction.create!(
      names: { "en" => "Capped" },
      percentage: 10,
      cap_amount: 20,
      cap_mode: "fiscal_year",
      visible: true)
    membership = memberships(:jane)
    membership.update!(
      basket_size: basket_sizes(:small),
      baskets_annual_price_change: -10,
      depot: depots(:farm),
      delivery_cycle: delivery_cycles(:mondays))
    membership.update_column(:renewal_opened_at, Time.current)
    login(members(:jane))

    get new_members_membership_renewal_path(decision: "renew")
    assert_response :success
    assert_select "input[name='membership[basket_quantity]'][min='1'][max='9'][value='1']"

    # Live pricing reflects basket_quantity: 3 (3 * 100 = 300)
    get members_renew_membership_path, params: {
      membership: {
        renewal_decision: "renew",
        renewal_note: "",
        basket_size_id: small_id,
        basket_quantity: 3,
        depot_id: farm_id,
        delivery_cycle_id: mondays_id
      }
    }
    assert_response :success
    assert_select "turbo-frame#pricing .pricing-amount", text: /300\.00/

    # Invalid quantities reject and keep submitted value on rerender
    [ "", "0", "10", "1.5" ].each do |invalid_qty|
      assert_no_difference -> { Membership.count } do
        post members_membership_renewal_path, params: {
          membership: {
            renewal_decision: "renew",
            basket_size_id: small_id,
            basket_quantity: invalid_qty,
            depot_id: farm_id,
            delivery_cycle_id: mondays_id
          }
        }
      end
      assert_response :unprocessable_entity
      assert_select ".membership_basket_quantity .error"
      if invalid_qty.present?
        assert_select "input[name='membership[basket_quantity]'][value='#{invalid_qty}']"
      end
    end

    # Valid renewal with basket_quantity: 3 clears baskets_annual_price_change,
    # updates default activity participations to 3 * 2 = 6, and skips capped reduction (30 > 20 cap)
    assert_difference -> { Membership.count }, 1 do
      post members_membership_renewal_path, params: {
        membership: {
          renewal_decision: "renew",
          basket_size_id: small_id,
          basket_quantity: 3,
          depot_id: farm_id,
          delivery_cycle_id: mondays_id,
          selected_price_reduction_id: reduction.id
        }
      }
    end
    assert_redirected_to members_memberships_path
    renewed = membership.reload.renewed_membership
    assert_equal 3, renewed.basket_quantity
    assert_equal 0, renewed.baskets_annual_price_change
    assert_equal 6, renewed.activity_participations_demanded_annually
    assert_nil renewed.membership_price_reduction
    assert_equal I18n.t("members.membership_renewals.create.flash.price_reduction_skipped"), flash[:alert]
  end

  test "renewal shows basket_quantity when setting is off if existing quantity is above 1 and preserves max above 9" do
    org(member_form_basket_quantity: false)
    membership = memberships(:jane)
    membership.update!(basket_quantity: 12)
    membership.update_column(:renewal_opened_at, Time.current)
    login(members(:jane))

    get new_members_membership_renewal_path(decision: "renew")
    assert_response :success
    assert_select "input[name='membership[basket_quantity]'][min='1'][max='12'][value='12']"

    assert_no_difference -> { Membership.count } do
      post members_membership_renewal_path, params: {
        membership: {
          renewal_decision: "renew",
          basket_size_id: membership.basket_size_id,
          basket_quantity: 13,
          depot_id: membership.depot_id,
          delivery_cycle_id: membership.delivery_cycle_id
        }
      }
    end
    assert_response :unprocessable_entity
    assert_select ".membership_basket_quantity .error", text: /less than or equal to 12/

    assert_difference -> { Membership.count }, 1 do
      post members_membership_renewal_path, params: {
        membership: {
          renewal_decision: "renew",
          basket_size_id: membership.basket_size_id,
          basket_quantity: 10,
          depot_id: membership.depot_id,
          delivery_cycle_id: membership.delivery_cycle_id
        }
      }
    end
    assert_redirected_to members_memberships_path
    assert_equal 10, membership.reload.renewed_membership.basket_quantity
  end

  test "renewal allows keeping basket_quantity 0 for complement-only membership when setting is on" do
    org(member_form_basket_quantity: true)
    membership = memberships(:jane)
    membership.update!(basket_quantity: 0)
    membership.update_column(:renewal_opened_at, Time.current)
    login(members(:jane))

    get new_members_membership_renewal_path(decision: "renew")
    assert_response :success
    assert_select "input[name='membership[basket_quantity]'][min='0'][max='9'][value='0']"

    # Live pricing with basket_quantity: 0 quotes only complements (bread: 4 * 10 = 40)
    get members_renew_membership_path, params: {
      membership: {
        renewal_decision: "renew",
        renewal_note: "",
        basket_size_id: small_id,
        basket_quantity: 0,
        depot_id: farm_id,
        delivery_cycle_id: thursdays_id,
        memberships_basket_complements_attributes: {
          "0" => { basket_complement_id: bread_id, quantity: 1 }
        }
      }
    }
    assert_response :success
    assert_select "turbo-frame#pricing .pricing-amount", text: /40\.00/

    assert_difference -> { Membership.count }, 1 do
      post members_membership_renewal_path, params: {
        membership: {
          renewal_decision: "renew",
          basket_size_id: membership.basket_size_id,
          basket_quantity: 0,
          depot_id: membership.depot_id,
          delivery_cycle_id: membership.delivery_cycle_id,
          memberships_basket_complements_attributes: {
            "0" => { basket_complement_id: bread_id, quantity: 1 }
          }
        }
      }
    end
    assert_redirected_to members_memberships_path
    assert_equal 0, membership.reload.renewed_membership.basket_quantity
  end

  test "renewal enforces complement cap for hidden complements, rejects fractional 0.5, and passes basket_quantity 0 to activity controller" do
    org(member_form_basket_quantity: false)
    membership = memberships(:jane)
    membership.update!(basket_quantity: 0)
    membership.update_column(:renewal_opened_at, Time.current)
    login(members(:jane))

    get new_members_membership_renewal_path(decision: "renew")
    assert_response :success
    assert_select "input[name='membership[basket_quantity]']", count: 0
    assert_select "[data-form-activity-basket-quantity-value='0']"

    # Hidden complement id cannot bypass the 9-unit cap
    hidden_complement = basket_complements(:cheese)
    hidden_complement.update!(visible: false)
    assert_no_difference -> { Membership.count } do
      post members_membership_renewal_path, params: {
        membership: {
          renewal_decision: "renew",
          basket_size_id: membership.basket_size_id,
          depot_id: membership.depot_id,
          delivery_cycle_id: membership.delivery_cycle_id,
          memberships_basket_complements_attributes: {
            "0" => { basket_complement_id: hidden_complement.id, quantity: 50 }
          }
        }
      }
    end
    assert_response :unprocessable_entity

    # Fractional complement quantity below 1 is rejected as non-integer and preserved
    assert_no_difference -> { Membership.count } do
      post members_membership_renewal_path, params: {
        membership: {
          renewal_decision: "renew",
          basket_size_id: membership.basket_size_id,
          depot_id: membership.depot_id,
          delivery_cycle_id: membership.delivery_cycle_id,
          memberships_basket_complements_attributes: {
            "0" => { basket_complement_id: bread_id, quantity: "0.5" }
          }
        }
      }
    end
    assert_response :unprocessable_entity
    assert_select ".quantity .error", text: /must be an integer/
    assert_select "input[name='membership[memberships_basket_complements_attributes][0][quantity]'][value='0.5']"
  end

  private

  def create_delivery_cycle_without_renewal_year_deliveries
    create_delivery_cycle(
      names: { en: "Early Season" },
      wdays: [ 4 ],
      last_cweek: 14,
      depots: Depot.kept.to_a).tap do |cycle|
      assert_operator cycle.deliveries_count_for(Current.fy_year), :positive?
      assert_equal 0, cycle.deliveries_count_for(Current.fy_year + 1)
    end
  end
end
