# frozen_string_literal: true

require "test_helper"

class MembershipRenewalTest < ActiveSupport::TestCase
  setup { travel_to "2024-01-01" }

  test "raises when no next year deliveries" do
    travel_to "2025-01-01"
    membership = memberships(:john_future)

    assert Delivery.future_year.count.zero?
    assert_raises(MembershipRenewal::MissingDeliveriesError) do
      MembershipRenewal.new(membership).renew!
    end
  end

  test "renews a membership without complements" do
    membership = memberships(:jane)
    membership.update!(
      billing_year_division: 4,
      basket_quantity: 2,
      basket_size_price: 32,
      basket_price_extra: 1,
      baskets_annual_price_change: 130,
      depot_price: 5,
      activity_participations_demanded_annually: 5,
      activity_participations_annual_price_change: -60)

    assert_difference "Membership.count", 1 do
      MembershipRenewal.new(membership).renew!
    end

    renewed_membership = membership.reload.renewed_membership
    assert_equal 4, renewed_membership.billing_year_division
    assert_equal membership.member_id, renewed_membership.member_id
    assert_equal membership.basket_size_id, renewed_membership.basket_size_id
    assert_equal 2, renewed_membership.basket_quantity
    assert_equal 30, renewed_membership.basket_size_price
    assert_equal 1, renewed_membership.basket_price_extra
    assert_equal 130, renewed_membership.baskets_annual_price_change
    assert_equal membership.depot_id, renewed_membership.depot_id
    assert_equal 4, renewed_membership.depot_price
    assert_equal 5, renewed_membership.activity_participations_demanded_annually
    assert_equal(-60, renewed_membership.activity_participations_annual_price_change)
    assert_equal Current.org.next_fiscal_year.beginning_of_year, renewed_membership.started_on
    assert_equal Current.org.next_fiscal_year.end_of_year, renewed_membership.ended_on
  end

  test "with basket size change" do
    membership = memberships(:jane)

    assert_difference "Membership.count", 1 do
      MembershipRenewal.new(membership).renew!(basket_size_id: medium_id)
    end

    renewed_membership = membership.reload.renewed_membership
    assert_equal medium_id, renewed_membership.basket_size_id
    assert_equal 20, renewed_membership.basket_size_price
  end

  test "renews a membership with basket_price_extra" do
    membership = memberships(:jane)
    membership.update!(basket_price_extra: 1)

    assert_difference "Membership.count", 1 do
      MembershipRenewal.new(membership).renew!(basket_price_extra: 4)
    end

    renewed_membership = membership.reload.renewed_membership
    assert_equal 4, renewed_membership.basket_price_extra
  end

  test "keeps committed basket_price_extra when feature is disabled" do
    membership = memberships(:jane)
    membership.update!(basket_price_extra: 3)
    org(features: Current.org.features - [ :basket_price_extra ])

    assert_difference "Membership.count", 1 do
      MembershipRenewal.new(membership).renew!(basket_price_extra: 9)
    end

    renewed_membership = membership.reload.renewed_membership
    assert_equal 3, renewed_membership.basket_price_extra
  end

  test "renews a membership with a new depot and delivery cycle" do
    membership = memberships(:jane)
    delivery_cycles(:mondays).update!(price: 2)

    assert_difference "Membership.count", 1 do
      MembershipRenewal.new(membership).renew!(
        depot_id: home_id,
        delivery_cycle_id: mondays_id)
    end

    renewed_membership = membership.reload.renewed_membership
    assert_equal home_id, renewed_membership.depot_id
    assert_equal 9, renewed_membership.depot_price
    assert_equal mondays_id, renewed_membership.delivery_cycle_id
    assert_equal 2, renewed_membership.delivery_cycle_price
  end

  test "with complements changes" do
    membership = memberships(:jane)
    membership.update!(basket_complements_annual_price_change: 10)

    assert_difference "Membership.count", 1 do
      MembershipRenewal.new(membership).renew!(
        memberships_basket_complements_attributes: {
          "0" => { basket_complement_id: bread_id, quantity: 1 },
          "1" => { basket_complement_id: eggs_id, quantity: 1 }
        }
      )
    end

    renewed_membership = membership.reload.renewed_membership
    assert_equal 0, renewed_membership.basket_complements_annual_price_change
    assert_equal 2, renewed_membership.memberships_basket_complements.count
  end

  test "with activity_participations_demanded_annually change" do
    org(activity_participations_form_max: 10, activity_price: 50)
    membership = memberships(:jane)
    membership.update!(
      activity_participations_demanded_annually: 5,
      activity_participations_annual_price_change: -100)
    assert_equal 3, membership.activity_participations_demanded_annually_by_default

    assert_difference "Membership.count", 1 do
      MembershipRenewal.new(membership).renew!(activity_participations_demanded_annually: 6)
    end

    renewed_membership = membership.reload.renewed_membership
    assert_equal 3, renewed_membership.activity_participations_demanded_annually_by_default
    assert_equal 6, renewed_membership.activity_participations_demanded_annually
    assert_equal(-150, renewed_membership.activity_participations_annual_price_change)
  end

  test "with activity_participations_demanded_annually not changing" do
    org(activity_participations_form_max: 10, activity_price: 50)
    membership = memberships(:jane)
    membership.update!(
      activity_participations_demanded_annually: 5,
      activity_participations_annual_price_change: -100)

    assert_difference "Membership.count", 1 do
      MembershipRenewal.new(membership).renew!(activity_participations_demanded_annually: 5)
    end

    renewed_membership = membership.reload.renewed_membership
    assert_equal 5, renewed_membership.activity_participations_demanded_annually
    assert_equal(-100, renewed_membership.activity_participations_annual_price_change)
  end

  test "with billing year division change" do
    membership = memberships(:jane)

    assert_difference "Membership.count", 1 do
      MembershipRenewal.new(membership).renew!(billing_year_division: 1)
    end

    renewed_membership = membership.reload.renewed_membership
    assert_equal 1, renewed_membership.billing_year_division
  end

  test "ignore optional attributes" do
    membership = memberships(:jane)
    membership.update!(
      baskets_annual_price_change: 130,
      activity_participations_demanded_annually: 5,
      activity_participations_annual_price_change: -60,
      basket_complements_annual_price_change: -32)
    org(membership_renewed_attributes: %w[activity_participations])

    assert_difference "Membership.count", 1 do
      MembershipRenewal.new(membership).renew!
    end

    renewed_membership = membership.reload.renewed_membership
    assert_equal 0, renewed_membership.baskets_annual_price_change
    assert_equal 5, renewed_membership.activity_participations_demanded_annually
    assert_equal(-60, renewed_membership.activity_participations_annual_price_change)
    assert_equal 0, renewed_membership.basket_complements_annual_price_change
  end

  test "does not copy forced annual numbers" do
    org(membership_renewed_attributes: %w[absences_included_annually activity_participations])
    membership = memberships(:jane)
    membership.update!(
      absences_included_annually: 5,
      force_absences_included_annually: true,
      activity_participations_demanded_annually: 4,
      force_activity_participations_demanded_annually: true)

    assert_difference "Membership.count", 1 do
      MembershipRenewal.new(membership).renew!
    end

    renewed = membership.reload.renewed_membership
    assert_equal 5, renewed.absences_included_annually
    assert_not renewed.force_absences_included_annually?
    assert_equal 4, renewed.activity_participations_demanded_annually
    assert_not renewed.force_activity_participations_demanded_annually?
  end

  test "carries over absences_included_annually when enabled" do
    org(membership_renewed_attributes: %w[absences_included_annually])
    membership = memberships(:jane)
    membership.update!(absences_included_annually: 5)

    assert_difference "Membership.count", 1 do
      MembershipRenewal.new(membership).renew!
    end

    renewed_membership = membership.reload.renewed_membership
    assert_equal 5, renewed_membership.absences_included_annually
  end

  test "resets absences_included_annually to delivery cycle default when disabled" do
    org(membership_renewed_attributes: %w[])
    membership = memberships(:jane)
    membership.update!(absences_included_annually: 5)
    membership.delivery_cycle.update!(absences_included_annually: 2)

    assert_difference "Membership.count", 1 do
      MembershipRenewal.new(membership).renew!
    end

    renewed_membership = membership.reload.renewed_membership
    assert_equal 2, renewed_membership.absences_included_annually
  end

  test "raises when the depot has no delivery cycle with deliveries in the renewal year" do
    membership = assign_depot_without_renewal_year_deliveries!(memberships(:jane))

    error = assert_raises(MembershipRenewal::MissingDeliveriesError) do
      MembershipRenewal.new(membership).renew!
    end

    assert_equal missing_depot_deliveries_message(membership), error.message
  end

  test "falls back to a depot cycle with deliveries in the renewal year, not a cycle off the depot" do
    good = create_delivery_cycle(name: "Has Deliveries", wdays: [ 1 ])
    good.update_column(:deliveries_counts, { "2024" => 10, "2025" => 10 })
    membership = assign_depot_without_renewal_year_deliveries!(
      memberships(:jane),
      extra_cycles: [ good ])

    assert_not_equal DeliveryCycle.primary, good
    assert_includes membership.depot.delivery_cycles, good
    assert_not_includes membership.depot.delivery_cycles, DeliveryCycle.primary

    assert_difference "Membership.count", 1 do
      MembershipRenewal.new(membership).renew!
    end

    renewed_membership = membership.reload.renewed_membership
    assert_equal good, renewed_membership.delivery_cycle
  end

  test "keeps delivery cycle with non-standard fiscal year when it has deliveries" do
    org(fiscal_year_start_month: 4)

    cycle_with_deliveries = DeliveryCycle.create!(
      names: { en: "Has Deliveries" },
      wdays: [ 1 ],
      depots: [ depots(:home) ],
      periods_attributes: [ { from_fy_month: 1, to_fy_month: 12 } ]
    )
    cycle_with_deliveries.update_column(:deliveries_counts, { "2025" => 10 })

    # Create a membership that fits the non-standard fiscal year (April 2024 - March 2025)
    member = members(:jane)
    membership = Membership.create!(
      member: member,
      basket_size: basket_sizes(:large),
      depot: depots(:bakery),
      delivery_cycle: cycle_with_deliveries,
      started_on: "2024-04-01",
      ended_on: "2025-03-31"
    )

    assert_difference "Membership.count", 1 do
      MembershipRenewal.new(membership).renew!
    end

    renewed_membership = membership.reload.renewed_membership
    assert_equal cycle_with_deliveries, renewed_membership.delivery_cycle
  end

  test "carries over alternate depot config unconditionally" do
    membership = memberships(:jane)
    membership.update!(
      delivery_cycle: delivery_cycles(:all),
      alternate_depot_id: depots(:home).id,
      alternate_depot_price: 9,
      alternate_delivery_cycle_id: delivery_cycles(:thursdays).id)

    assert_difference "Membership.count", 1 do
      MembershipRenewal.new(membership).renew!
    end

    renewed_membership = membership.reload.renewed_membership
    assert_equal depots(:home).id, renewed_membership.alternate_depot_id
    assert_equal 9, renewed_membership.alternate_depot_price
    assert_equal delivery_cycles(:thursdays).id, renewed_membership.alternate_delivery_cycle_id
  end

  test "rejects a delivery cycle not linked to the chosen depot" do
    depots(:farm).update!(delivery_cycles: [ delivery_cycles(:mondays) ])
    depots(:bakery).update!(delivery_cycles: [ delivery_cycles(:thursdays), delivery_cycles(:all) ])
    Current.reset
    membership = memberships(:jane)
    attrs = { depot_id: farm_id, delivery_cycle_id: thursdays_id }

    candidate = membership.dup
    assert_not MembershipRenewal.new(membership).validate_delivery_cycle(candidate, attrs)
    assert candidate.errors.added?(:delivery_cycle_id, :not_available_for_depot)

    error = assert_raises(ActiveRecord::RecordInvalid) do
      MembershipRenewal.new(membership).renew!(attrs)
    end
    assert error.record.errors.added?(:delivery_cycle_id, :not_available_for_depot)
  end

  test "allows keeping an unchanged admin-assigned delivery cycle not linked to the depot" do
    admin_cycle = create_delivery_cycle(
      names: { en: "Special" },
      wdays: [ 1 ],
      depots: [ depots(:home) ])
    membership = memberships(:jane)
    membership.update!(delivery_cycle: admin_cycle)

    assert_not_includes membership.depot.delivery_cycle_ids, admin_cycle.id

    assert_difference "Membership.count", 1 do
      MembershipRenewal.new(membership).renew!(
        depot_id: membership.depot_id,
        delivery_cycle_id: admin_cycle.id)
    end

    assert_equal admin_cycle.id, membership.reload.renewed_membership.delivery_cycle_id
  end

  test "rejects a discarded depot" do
    depots(:farm).discard!
    membership = memberships(:jane)

    [ { depot_id: farm_id }, { depot_id: farm_id, delivery_cycle_id: mondays_id } ].each do |attrs|
      candidate = membership.dup
      assert_not MembershipRenewal.new(membership).validate_delivery_cycle(candidate, attrs)
      assert candidate.errors.added?(:delivery_cycle_id, :not_available_for_depot)

      error = assert_raises(ActiveRecord::RecordInvalid) do
        MembershipRenewal.new(membership).renew!(attrs)
      end
      assert error.record.errors.added?(:delivery_cycle_id, :not_available_for_depot)
    end
  end

  test "resolves the new depot renewal-year delivery cycle when cycles are hidden" do
    depots(:farm).update!(delivery_cycles: [ delivery_cycles(:mondays) ])
    depots(:bakery).update!(delivery_cycles: [ delivery_cycles(:thursdays) ])
    depots(:home).update!(delivery_cycles: [ delivery_cycles(:all) ])
    Current.reset
    assert_not DeliveryCycle.visible?

    membership = memberships(:jane)

    assert_difference "Membership.count", 1 do
      MembershipRenewal.new(membership).renew!(depot_id: farm_id)
    end

    renewed = membership.reload.renewed_membership
    assert_equal farm_id, renewed.depot_id
    assert_equal mondays_id, renewed.delivery_cycle_id
  end

  test "rejects switching depots without a cycle when cycles are visible and current cycle is unavailable" do
    depots(:farm).update!(delivery_cycles: [ delivery_cycles(:mondays) ])
    depots(:bakery).update!(delivery_cycles: [ delivery_cycles(:thursdays), delivery_cycles(:all) ])
    Current.reset
    assert DeliveryCycle.visible?

    membership = memberships(:jane)
    attrs = { depot_id: farm_id }

    candidate = membership.dup
    assert_not MembershipRenewal.new(membership).validate_delivery_cycle(candidate, attrs)
    assert candidate.errors.added?(:delivery_cycle_id, :not_available_for_depot)
  end

  test "skips depot delivery cycle validation when membership_renewal_depot_update is disabled" do
    org(membership_renewal_depot_update: false)
    depots(:farm).update!(delivery_cycles: [ delivery_cycles(:mondays) ])
    Current.reset
    membership = memberships(:jane)
    attrs = { depot_id: farm_id, delivery_cycle_id: thursdays_id }

    assert MembershipRenewal.new(membership).valid_delivery_cycle?(attrs)
  end
end
