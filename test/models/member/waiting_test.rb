# frozen_string_literal: true

require "test_helper"

class Member::WaitingTest < ActiveSupport::TestCase
  test "sets first organization billing_year_divisions by default" do
    Current.org.billing_year_divisions = [ 4, 12 ]
    member = members(:aria)
    member.update(waiting_billing_year_division: nil)

    assert_equal 12, member.waiting_billing_year_division
  end

  test "sets last organization billing_year_divisions by default" do
    Current.org.billing_year_divisions = [ 4, 12 ]
    member = members(:aria)
    member.update(waiting_billing_year_division: 1)

    assert_equal 12, member.waiting_billing_year_division
  end

  test "only accepts organization billing_year_divisions" do
    Current.org.billing_year_divisions = [ 1, 12 ]
    member = members(:aria)

    member.update(waiting_billing_year_division: 3)
    assert_equal 12, member.waiting_billing_year_division

    member.update(waiting_billing_year_division: 1)
    assert member.save!
  end

  test "validates waiting_basket_size presence when a depot is set" do
    member = build_member(
      waiting_basket_size: nil,
      waiting_depot: depots(:farm))

    assert_not member.valid?
    assert_includes member.errors[:waiting_basket_size_id], "can't be blank"
  end

  test "validates waiting_basket_size_id presence on public create in membership mode" do
    member = build_member(public_create: true, waiting_basket_size_id: nil)

    assert_not member.valid?
    assert_includes member.errors[:waiting_basket_size_id], "can't be blank"

    member.waiting_basket_size_id = 0
    assert member.valid?

    BasketSize.update_all(visible: false)
    member.waiting_basket_size_id = nil
    assert member.valid?
  end

  test "validates waiting_basket_size_id presence on public_create update" do
    member = members(:mary)
    member.public_create = true

    assert_not member.valid?
    assert_includes member.errors[:waiting_basket_size_id], "can't be blank"
  end

  test "validates waiting_depot presence on public_create update when a basket size is set" do
    member = members(:mary)
    member.public_create = true
    member.waiting_basket_size = basket_sizes(:small)

    assert_not member.valid?
    assert_includes member.errors[:waiting_depot_id], "can't be blank"
  end

  test "assign_waiting_from_last_membership copies catalog-matching last membership choices" do
    travel_to "2024-01-01"
    member = members(:mary)
    membership = create_membership(
      member: member,
      basket_size: basket_sizes(:small),
      depot: depots(:farm),
      delivery_cycle: delivery_cycles(:mondays),
      billing_year_division: 1,
      activity_participations_demanded_annually: 2,
      started_on: "2023-01-01",
      ended_on: "2023-12-31",
      memberships_basket_complements_attributes: {
        "0" => { basket_complement_id: bread_id, quantity: 2 }
      })
    member.reload.assign_waiting_from_last_membership

    assert_equal membership.basket_size_id, member.waiting_basket_size_id
    assert_equal membership.depot_id, member.waiting_depot_id
    assert_equal membership.delivery_cycle_id, member.waiting_delivery_cycle_id
    assert_equal 1, member.waiting_billing_year_division
    assert_equal 2, member.waiting_activity_participations_demanded_annually
    complement = member.members_basket_complements.find { |mbc| mbc.basket_complement_id == bread_id }
    assert_equal 2, complement.quantity
  end

  test "assign_waiting_from_last_membership drops ids that are no longer in the public catalog" do
    travel_to "2024-01-01"
    create_membership(
      member: members(:mary),
      basket_size: basket_sizes(:small),
      depot: depots(:farm),
      started_on: "2023-01-01",
      ended_on: "2023-12-31")
    basket_sizes(:small).update!(visible: false)
    depots(:farm).update!(visible: false)

    member = members(:mary).reload
    member.assign_waiting_from_last_membership

    assert_nil member.waiting_basket_size_id
    assert_nil member.waiting_depot_id
  end

  test "validates waiting_basket_size_id not required on public create in shop mode" do
    org(member_form_mode: "shop")
    member = build_member(public_create: true, waiting_basket_size_id: nil, shop_depot_id: depots(:farm).id)

    assert member.valid?
  end

  test "allows blank waiting_basket_price_extra" do
    member = build_member(
      public_create: true,
      waiting_basket_size: basket_sizes(:small),
      waiting_depot: depots(:farm),
      waiting_delivery_cycle: delivery_cycles(:mondays),
      waiting_basket_price_extra: nil)

    assert member.valid?
  end

  test "validates waiting_depot presence" do
    member = build_member(
      waiting_basket_size: basket_sizes(:small),
      waiting_depot: nil)

    assert_not member.valid?
    assert_includes member.errors[:waiting_depot_id], "can't be blank"
  end

  test "validates waiting_membership_started_on presence for admin create when waiting list is disabled" do
    org(features: Current.org.features - [ :waiting_list ])
    member = build_member(
      waiting_basket_size: basket_sizes(:small),
      waiting_depot: depots(:farm))

    assert_not member.valid?
    assert_includes member.errors[:waiting_membership_started_on], "can't be blank"

    member.waiting_membership_started_on = Date.current
    assert member.valid?
  end

  test "validates waiting_membership_started_on is not in the past when changed" do
    travel_to "2024-05-01"
    member = members(:aria)

    member.waiting_membership_started_on = Date.yesterday

    assert_not member.valid?
    assert_includes member.errors.details[:waiting_membership_started_on].pluck(:error), :date_after_or_equal_to
  end

  test "ignores stale persisted waiting_membership_started_on when it was not changed" do
    travel_to "2024-05-01"
    member = members(:aria)
    member.update_columns(waiting_membership_started_on: Date.yesterday)
    member.reload

    assert member.valid?
    assert_nil member[:waiting_membership_started_on]
  end

  test "validates waiting_activity_participations_demanded_annually on public create" do
    member = build_member(
      waiting_activity_participations_demanded_annually: nil,
      waiting_basket_size_id: 0,
      public_create: true)

    org(activity_participations_form_min: 2)
    member.update(waiting_activity_participations_demanded_annually: 1)
    assert_not member.valid?
    member.update(waiting_activity_participations_demanded_annually: 2)
    assert member.valid?

    org(activity_participations_form_max: 4)
    member.update(waiting_activity_participations_demanded_annually: 5)
    assert_not member.valid?
    member.update(waiting_activity_participations_demanded_annually: 4)
    assert member.valid?
    member.update(waiting_activity_participations_demanded_annually: 3)
    assert member.valid?
  end

  test "set_default_waiting_delivery_cycle" do
    travel_to "2024-01-01"
    member = members(:aria)
    member.update!(waiting_delivery_cycle_id: nil)

    assert_equal delivery_cycles(:all), member.waiting_delivery_cycle
  end

  test "set_default_waiting_delivery_cycle picks from the chosen depot cycles" do
    travel_to "2024-01-01"
    depots(:farm).update!(delivery_cycles: [ delivery_cycles(:mondays) ])
    depots(:bakery).update!(delivery_cycles: [ delivery_cycles(:all) ])
    Current.reset

    member = build_member(
      public_create: true,
      waiting_basket_size: basket_sizes(:small),
      waiting_depot: depots(:farm),
      waiting_delivery_cycle_id: nil)

    assert_predicate member, :valid?, member.errors.full_messages.join(", ")
    assert_equal delivery_cycles(:mondays), member.waiting_delivery_cycle
  end

  test "validates waiting_delivery_cycle belongs to waiting_depot on public_create" do
    depots(:farm).update!(delivery_cycles: [ delivery_cycles(:mondays) ])
    depots(:bakery).update!(delivery_cycles: [ delivery_cycles(:thursdays) ])

    member = build_member(
      public_create: true,
      waiting_basket_size: basket_sizes(:small),
      waiting_depot: depots(:farm),
      waiting_delivery_cycle: delivery_cycles(:thursdays))

    assert_not member.valid?
    assert_includes member.errors[:waiting_delivery_cycle_id], "is not available for the selected depot"

    member.waiting_delivery_cycle = delivery_cycles(:mondays)
    assert_predicate member, :valid?, member.errors.full_messages.join(", ")
  end

  test "rejects discarded or nonexistent waiting_delivery_cycle on public_create" do
    depots(:farm).update!(delivery_cycles: [ delivery_cycles(:mondays) ])
    other_cycle = create_delivery_cycle(name: "Archived", depots: [ depots(:farm) ])
    other_cycle.discard

    member = build_member(
      public_create: true,
      waiting_basket_size: basket_sizes(:small),
      waiting_depot: depots(:farm),
      waiting_delivery_cycle_id: other_cycle.id)

    assert_not member.valid?
    assert_includes member.errors[:waiting_delivery_cycle_id], "is not available for the selected depot"

    member.waiting_delivery_cycle_id = 999_999
    assert_not member.valid?
    assert_includes member.errors[:waiting_delivery_cycle_id], "is not available for the selected depot"
  end

  test "allows hidden delivery cycle linked to waiting_depot on public_create" do
    travel_to "2024-01-01"
    depots(:farm).update!(visible: false, delivery_cycles: [ delivery_cycles(:mondays) ])
    Current.reset

    member = build_member(
      public_create: true,
      waiting_basket_size: basket_sizes(:small),
      waiting_depot: depots(:farm),
      waiting_delivery_cycle: delivery_cycles(:mondays))

    assert_predicate member, :valid?, member.errors.full_messages.join(", ")
  end

  test "allows admin to assign a waiting_delivery_cycle not linked to waiting_depot" do
    depots(:farm).update!(delivery_cycles: [ delivery_cycles(:mondays) ])

    member = build_member(
      waiting_basket_size: basket_sizes(:small),
      waiting_depot: depots(:farm),
      waiting_delivery_cycle: delivery_cycles(:thursdays))

    assert_predicate member, :valid?, member.errors.full_messages.join(", ")

    aria = members(:aria)
    aria.waiting_depot = depots(:farm)
    aria.waiting_delivery_cycle = delivery_cycles(:thursdays)
    assert_predicate aria, :valid?, aria.errors.full_messages.join(", ")
  end

  test "inactive member with complete waiting request moves to waiting on save" do
    member = members(:mary)

    assert_changes -> { member.state }, from: "inactive", to: "waiting" do
      member.update!(
        waiting_basket_size: basket_sizes(:small),
        waiting_depot: depots(:farm),
        waiting_delivery_cycle: delivery_cycles(:mondays),
        waiting_billing_year_division: 1)
    end
    assert member.waiting_started_at > 1.minute.ago
    assert_equal 30, member.annual_fee
  end

  test "inactive member with complete waiting request ignores direct start date and moves to waiting" do
    member = members(:mary)

    assert_changes -> { member.state }, from: "inactive", to: "waiting" do
      member.update!(
        waiting_membership_started_on: Date.current,
        waiting_basket_size: basket_sizes(:small),
        waiting_depot: depots(:farm),
        waiting_delivery_cycle: delivery_cycles(:mondays),
        waiting_billing_year_division: 1)
    end
    assert member.waiting_started_at > 1.minute.ago
    assert_nil member.waiting_membership_started_on
  end

  test "inactive member with partial waiting request is invalid" do
    member = members(:mary)

    assert_not member.update(waiting_basket_size: basket_sizes(:small))
    assert_includes member.errors[:waiting_depot], "can't be blank"
    assert_includes member.errors[:waiting_delivery_cycle], "can't be blank"
    assert member.reload.inactive?
  end

  test "can_create_membership? returns true for waiting member with complete waiting data" do
    travel_to "2024-05-01"

    member = Member.new(
      state: "waiting",
      waiting_basket_size_id: basket_sizes(:medium).id,
      waiting_depot_id: depots(:farm).id,
      waiting_delivery_cycle_id: delivery_cycles(:mondays).id,
      waiting_basket_price_extra: 0,
      waiting_activity_participations_demanded_annually: 0,
      waiting_billing_year_division: 1)
    assert member.can_create_membership?
  end

  test "can_create_membership? returns true when optional waiting values are blank" do
    travel_to "2024-05-01"

    member = Member.new(
      state: "waiting",
      waiting_basket_size_id: basket_sizes(:medium).id,
      waiting_depot_id: depots(:farm).id,
      waiting_delivery_cycle_id: delivery_cycles(:mondays).id,
      waiting_basket_price_extra: nil,
      waiting_activity_participations_demanded_annually: nil,
      waiting_billing_year_division: 1)
    assert member.can_create_membership?
  end

  test "can_create_membership? returns false if any required waiting id is missing" do
    travel_to "2024-05-01"

    base = {
      state: "waiting",
      waiting_basket_size_id: basket_sizes(:medium).id,
      waiting_depot_id: depots(:farm).id,
      waiting_delivery_cycle_id: delivery_cycles(:mondays).id,
      waiting_billing_year_division: 1
    }
    assert_not Member.new(base.merge(waiting_basket_size_id: nil)).can_create_membership?
    assert_not Member.new(base.merge(waiting_depot_id: nil)).can_create_membership?
    assert_not Member.new(base.merge(waiting_delivery_cycle_id: nil)).can_create_membership?
    assert_not Member.new(base.merge(waiting_billing_year_division: nil)).can_create_membership?
    assert_not Member.new(state: "waiting").can_create_membership?
  end

  test "can_create_membership? returns false for non-waiting members" do
    travel_to "2024-05-01"

    member = Member.new(
      state: "active",
      waiting_basket_size_id: basket_sizes(:medium).id,
      waiting_depot_id: depots(:farm).id,
      waiting_delivery_cycle_id: delivery_cycles(:mondays).id,
      waiting_basket_price_extra: 0,
      waiting_activity_participations_demanded_annually: 0,
      waiting_billing_year_division: 1)
    assert_not member.can_create_membership?
  end

  test "waiting_membership_start_on uses fresh direct start date" do
    travel_to "2024-05-01"
    member = members(:aria)
    member.update!(waiting_membership_started_on: Date.new(2024, 5, 20))

    assert_equal Date.new(2024, 5, 20), member.waiting_membership_started_on
    assert_equal Date.new(2024, 5, 20), member.waiting_membership_start_on
  end

  test "waiting_membership_start_on ignores stale direct start date" do
    travel_to "2024-05-01"
    member = members(:aria)
    member.update_columns(waiting_membership_started_on: Date.new(2024, 4, 29))
    member.reload

    assert member.stale_waiting_membership_started_on?
    assert_nil member.fresh_waiting_membership_started_on
    assert_equal Date.new(2024, 5, 1), member.waiting_membership_start_on
  end

  test "waiting_membership_start_on uses fiscal year start when next delivery is in a future fiscal year" do
    travel_to "2024-12-30"
    Current.reset
    member = members(:aria)

    assert_equal Date.new(2025, 1, 1), member.waiting_membership_start_on

    membership = member.create_membership_from_waiting_request!
    assert_equal Date.new(2025, 1, 1), membership.started_on
    assert_equal Date.new(2025, 12, 31), membership.ended_on
  end

  test "waiting_membership_start_on keeps explicit fresh start date precedence in future fiscal year" do
    travel_to "2024-12-30"
    Current.reset
    member = members(:aria)
    member.update!(waiting_membership_started_on: Date.new(2025, 4, 1))

    assert_equal Date.new(2025, 4, 1), member.waiting_membership_start_on
  end

  test "same-year membership blocks activation and direct validation" do
    travel_to "2024-05-01"
    member = members(:aria)
    membership = past_same_year_membership!(member)

    assert member.waiting_membership_year_taken?
    assert_equal membership, member.waiting_membership_blocking
    assert_not member.can_create_membership?
    assert member.activation_waiting_membership_year_taken?
    assert_not member.activation_waiting_membership_no_delivery?

    member.update!(state: "pending", validated_at: nil, waiting_membership_started_on: Date.new(2024, 5, 6))

    assert_not member.validation_creates_membership?
    assert member.validation_waiting_membership_year_taken?

    error = assert_raises(ActiveRecord::RecordInvalid) { member.validate!(admins(:super)) }
    assert_includes error.record.errors.full_messages.to_sentence, "already has a membership"
    assert member.reload.pending?
  end

  test "membership in another fiscal year does not block activation" do
    travel_to "2024-05-01"
    member = members(:aria)
    past_same_year_membership!(member, started_on: Date.new(2023, 4, 3), ended_on: Date.new(2023, 6, 5))

    assert_not member.waiting_membership_year_taken?
    assert member.can_create_membership?
  end

  test "direct start date requires matching deliveries in the membership period" do
    travel_to "2024-05-01"
    member = members(:aria)
    member.update!(waiting_membership_started_on: Date.new(2024, 6, 10))

    assert_not member.waiting_membership_deliveries?
    assert_not member.can_create_membership?
    assert member.activation_waiting_membership_no_delivery?

    member.update!(state: "pending", validated_at: nil)

    assert member.validation_waiting_membership_no_delivery?
    assert_not member.validation_creates_membership?
  end

  test "membership_request? treats annually 0 as a request" do
    member = Member.new(waiting_activity_participations_demanded_annually: 0)

    assert member.membership_request?

    member.waiting_activity_participations_demanded_annually = nil

    assert_not member.membership_request?
  end

  test "create_membership_from_waiting_request! starts on today when next delivery is in the current fiscal year" do
    travel_to "2024-05-01"
    member = members(:aria)

    membership = member.create_membership_from_waiting_request!

    assert_equal Date.new(2024, 5, 1), membership.started_on
    assert_equal Date.new(2024, 5, 6), membership.first_delivery.date
    assert_equal 5, membership.baskets_count
    assert member.reload.active?
  end

  test "create_membership_from_waiting_request! auto-fills price when annually is 0" do
    travel_to "2024-05-01"
    member = members(:aria)

    membership = member.create_membership_from_waiting_request!

    assert_equal 0, membership.activity_participations_demanded_annually
    assert_equal 0, membership.activity_participations_demanded
    assert_equal 50, membership.activity_participations_annual_price_change
  end

  test "create_membership_from_waiting_request! uses fresh direct start date" do
    travel_to "2024-05-01"
    member = members(:aria)
    member.update!(waiting_membership_started_on: Date.new(2024, 5, 20))

    membership = member.create_membership_from_waiting_request!

    assert_equal Date.new(2024, 5, 20), membership.started_on
    assert member.reload.active?
  end

  test "create_membership_from_waiting_request! uses defaults for blank optional waiting values" do
    travel_to "2024-05-01"
    member = members(:aria)
    member.update!(
      waiting_basket_price_extra: nil,
      waiting_activity_participations_demanded_annually: nil)

    membership = member.create_membership_from_waiting_request!

    assert_equal 0, membership.basket_price_extra
    assert_equal membership.activity_participations_demanded_annually_by_default,
      membership.activity_participations_demanded_annually
  end

  test "a waiting price reduction uses the quoted membership gross" do
    travel_to "2024-05-01"
    org(features: Current.org.features | [ "price_reductions" ])
    member = members(:aria)
    reduction = PriceReduction.create!(names: { "en" => "Caritas" }, percentage: 10)
    member.update!(waiting_price_reduction: reduction)

    assert_nil member.waiting_price_reduction_skip_reason
    assert member.send(:waiting_price_reduction_gross).positive?
  end

  test "a waiting reduction without its card fails the admin form" do
    travel_to "2024-05-01"
    org(features: Current.org.features | [ "price_reductions" ])
    member = members(:aria)
    reduction = PriceReduction.create!(
      names: { "en" => "Culture" },
      percentage: 10,
      price_reduction_card: culture_card)

    assert_not member.update(waiting_price_reduction: reduction)
    assert member.errors.of_kind?(:waiting_price_reduction, :card_required)
    assert_nil member.reload.waiting_price_reduction_id
  end

  test "a waiting reduction with an expired card fails the admin form" do
    travel_to "2024-12-30"
    Current.reset
    org(features: Current.org.features | [ "price_reductions" ])
    member = members(:aria)
    reduction = PriceReduction.create!(
      names: { "en" => "Culture" },
      percentage: 10,
      price_reduction_card: culture_card)
    member.member_cards.create!(
      price_reduction_card: culture_card,
      name: "Ada",
      number: "CC-1",
      expires_on: Date.current)
    on = member.waiting_membership_start_on

    assert on > Date.current
    assert_not member.update(waiting_price_reduction: reduction)
    assert member.errors.of_kind?(:waiting_price_reduction, :card_expired)
    assert member.member_cards.first.errors.of_kind?(:expires_on, :expired)
  end

  test "a pending reduction with a valid card is saved" do
    travel_to "2024-05-01"
    org(features: Current.org.features | [ "price_reductions" ])
    member = members(:aria)
    member.update_column(:state, "pending")
    reduction = PriceReduction.create!(
      names: { "en" => "Culture" },
      percentage: 10,
      price_reduction_card: culture_card)
    member.member_cards.create!(
      price_reduction_card: culture_card,
      name: "Ada",
      number: "CC-1",
      expires_on: member.waiting_membership_start_on)

    assert member.update(waiting_price_reduction: reduction)
  end

  test "an active member can keep a waiting reduction without a card" do
    travel_to "2024-05-01"
    org(features: Current.org.features | [ "price_reductions" ])
    member = members(:jane)
    reduction = PriceReduction.create!(
      names: { "en" => "Culture" },
      percentage: 10,
      price_reduction_card: culture_card)

    assert member.update(waiting_price_reduction: reduction)
  end

  test "a used unique promotion fails the waiting form instead of raising" do
    member = members(:aria)
    used = Promotion.create!(name: "Gift", amount: 10, max_uses: 1)
    PromotionClaim.claim!(members(:jane), used)

    assert_not member.update(waiting_promotion: used)
    assert_includes member.errors[:waiting_promotion], "is no longer valid"
    assert_nil member.reload.waiting_promotion_id
  end

  test "waiting_membership_preview matches created membership pricing without DB writes" do
    travel_to "2024-05-01"
    org(
      features: Current.org.features | %w[absence activity basket_price_extra price_reductions],
      trial_baskets_count: 2,
      basket_price_extra_dynamic_pricing: "{{ extra | times: 1.5 }}",
      activity_price: 50)
    depots(:farm).update!(price: 2)
    delivery_cycles(:thursdays).update!(price: 1.5, absences_included_annually: 2)
    deliveries(:thursday_6).update!(basket_size_price_percentage: 50)
    reduction = PriceReduction.create!(names: { "en" => "Solidarity" }, percentage: 10)
    promotion = Promotion.create!(name: "Welcome", amount: 15)

    member = members(:aria)
    member.update!(
      waiting_depot: depots(:farm),
      waiting_delivery_cycle: delivery_cycles(:thursdays),
      waiting_basket_price_extra: 2,
      waiting_activity_participations_demanded_annually: 0,
      waiting_price_reduction: reduction,
      waiting_promotion: promotion,
      members_basket_complements_attributes: {
        "0" => { basket_complement_id: bread_id, quantity: 1 }
      })

    claim = member.promotion_claims.occupying.first
    preview = nil
    assert_no_difference [ "Membership.count", "Basket.count", "MembershipPriceReduction.count", "PromotionClaim.count" ] do
      preview = member.waiting_membership_preview
    end

    assert preview.new_record?
    assert_nil claim.reload.membership_id
    assert_nil claim.benefit_amount
    assert_equal 0, member.memberships.size

    created = member.create_membership_from_waiting_request!.reload

    assert_equal created.started_on, preview.started_on
    assert_equal created.ended_on, preview.ended_on
    assert_equal created.baskets_count, preview.baskets_count
    assert_equal created.basket_sizes_price, preview.basket_sizes_price
    assert_equal created.basket_complements_price, preview.basket_complements_price
    assert_equal created.baskets_price_extra, preview.baskets_price_extra
    assert_equal created.depots_price, preview.depots_price
    assert_equal created.deliveries_price, preview.deliveries_price
    assert_equal created.activity_participations_annual_price_change, preview.activity_participations_annual_price_change
    assert_equal created.price_reduction_amount, preview.price_reduction_amount
    assert_equal created.promotion_claim.benefit_amount, preview.promotion_claim.benefit_amount
    assert_equal created.price, preview.price
  end

  test "waiting_membership_preview skips price reduction when cap is exceeded" do
    travel_to "2024-05-01"
    org(features: Current.org.features | [ "price_reductions" ])
    reduction = PriceReduction.create!(
      names: { "en" => "Capped" },
      fixed_amount: 50,
      cap_amount: 10)
    member = members(:aria)
    member.update!(waiting_price_reduction: reduction)

    preview = member.waiting_membership_preview
    created = member.create_membership_from_waiting_request!

    assert_equal 0, preview.price_reduction_amount
    assert_equal created.price, preview.price
  end

  test "waiting_membership_preview handles absences_billed false and overlapping absences" do
    travel_to "2024-05-01"
    org(
      features: Current.org.features | [ "absence" ],
      absences_billed: false)
    member = members(:aria)
    member.absences.create!(started_on: "2024-05-12", ended_on: "2024-05-14")

    preview = member.waiting_membership_preview
    created = member.create_membership_from_waiting_request!

    assert_equal created.baskets_count, preview.baskets_count
    assert_equal created.price, preview.price
  end

  test "waiting_membership_preview handles non-January fiscal year and explicit direct start date" do
    travel_to "2024-05-01"
    org(fiscal_year_start_month: 4)
    Current.reset
    member = members(:aria)
    member.update!(waiting_membership_started_on: Date.new(2024, 5, 20))

    preview = member.waiting_membership_preview
    created = member.create_membership_from_waiting_request!

    assert_equal Date.new(2024, 5, 20), preview.started_on
    assert_equal Date.new(2025, 3, 31), preview.ended_on
    assert_equal created.baskets_count, preview.baskets_count
    assert_equal created.price, preview.price
  end

  test "waiting_membership_preview returns nil when request is incomplete or has no upcoming delivery" do
    travel_to "2024-05-01"
    incomplete = Member.new(state: "pending", waiting_depot: depots(:farm))
    assert_nil incomplete.waiting_membership_preview

    travel_to "2026-01-01"
    Current.reset
    assert_nil members(:aria).waiting_membership_preview
  end

  test "waiting_for_membership? and scope :waiting include active shop-depot members on the waiting list" do
    travel_to "2024-05-01"
    org(features: Current.org.features | [ :shop ])
    regular_waiting = members(:aria)
    shop_only = members(:mary)
    shop_only.update!(shop_depot: depots(:farm))

    assert regular_waiting.waiting_for_membership?
    assert_includes Member.waiting, regular_waiting
    assert_not shop_only.waiting_for_membership?
    assert_not_includes Member.waiting, shop_only
    assert_not shop_only.can_create_membership?

    assert MemberRegistration.new(shop_only, {
      waiting_basket_size_id: basket_sizes(:small).id,
      waiting_depot_id: depots(:bakery).id,
      waiting_delivery_cycle_id: delivery_cycles(:thursdays).id,
      waiting_billing_year_division: 1
    }).save
    shop_only.reload
    assert_not shop_only.waiting_for_membership?
    assert_not_includes Member.waiting, shop_only

    shop_only.validate!(admins(:super))
    shop_only.reload

    assert shop_only.active?
    assert_not shop_only.waiting?
    assert shop_only.waiting_for_membership?
    assert_includes Member.waiting, shop_only
    assert shop_only.can_create_membership?
    assert_not shop_only.can_re_register?

    org(features: Current.org.features - [ :waiting_list ])
    regular_waiting.update_column(:state, "inactive")
    assert Member.waiting_list_available?
  end

  test "activation_waiting_membership_blocked? applies to active shop-depot members on the waiting list" do
    travel_to "2024-05-01"
    org(features: Current.org.features | [ :shop ])
    member = members(:mary)
    member.update!(shop_depot: depots(:farm))
    past_same_year_membership!(member)
    member.update_columns(
      state: "active",
      shop_depot_id: depots(:farm).id,
      waiting_started_at: Time.current)
    member.reload

    assert member.waiting_for_membership?
    assert_not member.can_create_membership?
    assert member.activation_waiting_membership_year_taken?
    assert member.activation_waiting_membership_blocked?

    travel_to "2026-01-01"
    Current.reset
    assert_not member.can_create_membership?
    assert member.activation_waiting_membership_no_delivery?
    assert member.activation_waiting_membership_blocked?
  end

  test "clearing waiting fields on an active shop-depot waiting member removes them from the waiting list while keeping shop access" do
    travel_to "2024-05-01"
    org(features: Current.org.features | [ :shop ])
    member = members(:mary)
    member.update!(shop_depot: depots(:farm))
    promotion = Promotion.create!(name: "Welcome", amount: 15)
    assert MemberRegistration.new(member, {
      waiting_basket_size_id: basket_sizes(:small).id,
      waiting_depot_id: depots(:bakery).id,
      waiting_delivery_cycle_id: delivery_cycles(:thursdays).id,
      waiting_billing_year_division: 1
    }, promotion: promotion).save
    member.reload.validate!(admins(:super))
    member.reload
    claim = member.promotion_claims.last

    assert member.waiting_for_membership?
    assert_not claim.voided?

    member.update!(
      waiting_basket_size_id: nil,
      waiting_depot_id: nil,
      waiting_delivery_cycle_id: nil,
      waiting_basket_price_extra: nil,
      waiting_activity_participations_demanded_annually: nil)
    member.reload

    assert member.active?
    assert_equal depots(:farm).id, member.shop_depot_id
    assert_nil member.waiting_started_at
    assert_nil member.waiting_billing_year_division
    assert_nil member.waiting_promotion_id
    assert claim.reload.voided?
    assert_not member.waiting_for_membership?
    assert_not_includes Member.waiting, member
    assert member.can_re_register?
  end

  test "waiting_price_reduction_card_usable validates cards for active shop-depot waiting members" do
    travel_to "2024-05-01"
    org(features: Current.org.features | %w[shop price_reductions])
    reduction = PriceReduction.create!(
      names: { "en" => "Culture" },
      percentage: 10,
      price_reduction_card: culture_card)
    member = members(:mary)
    member.update!(shop_depot: depots(:farm))
    assert MemberRegistration.new(member, {
      waiting_basket_size_id: basket_sizes(:small).id,
      waiting_depot_id: depots(:farm).id,
      waiting_delivery_cycle_id: delivery_cycles(:mondays).id,
      waiting_billing_year_division: 1
    }).save
    member.reload.validate!(admins(:super))
    member.reload

    member.waiting_price_reduction = reduction
    assert_not member.valid?
    assert member.errors.of_kind?(:waiting_price_reduction, :card_required)
  end

  test "validates waiting_basket_quantity bounds for public and admin writes" do
    org(member_form_basket_quantity: true)
    base = {
      waiting_basket_size: basket_sizes(:small),
      waiting_depot: depots(:farm),
      waiting_delivery_cycle: delivery_cycles(:mondays),
      waiting_billing_year_division: 1
    }

    member = build_member(**base, public_create: true, waiting_basket_quantity: 3)
    assert member.valid?

    [ nil, "", 0, -1, 10, "1.5" ].each do |invalid|
      member = build_member(**base, public_create: true, waiting_basket_quantity: invalid)
      assert_not member.valid?, "expected #{invalid.inspect} to be invalid on public_create"
      assert member.errors[:waiting_basket_quantity].any?
    end

    support = build_member(public_create: true, waiting_basket_size_id: 0, waiting_basket_quantity: nil)
    assert support.valid?

    admin_member = build_member(**base, waiting_basket_quantity: 12, waiting_membership_started_on: Date.current)
    assert admin_member.valid?

    admin_invalid = build_member(**base, waiting_basket_quantity: 0, waiting_membership_started_on: Date.current)
    assert_not admin_invalid.valid?
    assert admin_invalid.errors[:waiting_basket_quantity].any?
  end

  test "create_membership_from_waiting_request! copies waiting_basket_quantity and clears it" do
    travel_to "2024-05-01"
    member = members(:aria)
    member.update!(waiting_basket_quantity: 3)

    assert_equal "3x Medium", member.waiting_basket_description

    preview = member.waiting_membership_preview
    membership = member.create_membership_from_waiting_request!.reload

    assert_equal 3, membership.basket_quantity
    assert_equal [ 3 ], membership.baskets.pluck(:quantity).uniq
    assert_equal membership.price, preview.price
    assert_nil member.reload.waiting_basket_quantity
  end

  test "waiting_price_reduction_gross multiplies by waiting_basket_quantity" do
    travel_to "2024-05-01"
    org(features: Current.org.features | [ "price_reductions" ])
    member = members(:aria)
    member.update!(waiting_basket_quantity: 1)
    single_gross = member.send(:waiting_price_reduction_gross)

    member.update!(waiting_basket_quantity: 3)
    triple_gross = member.send(:waiting_price_reduction_gross)

    assert_equal single_gross * 3, triple_gross

    reduction = PriceReduction.create!(
      names: { "en" => "Capped" },
      percentage: 10,
      cap_amount: (single_gross * 0.2).round(2))
    member.update!(waiting_price_reduction: reduction)

    assert_equal :cap, member.waiting_price_reduction_skip_reason
  end

  test "assign_waiting_from_last_membership respects member_form_basket_quantity and caps prefilled complement quantities" do
    travel_to "2024-01-01"
    member = members(:mary)
    create_membership(
      member: member,
      basket_size: basket_sizes(:small),
      basket_quantity: 3,
      depot: depots(:farm),
      delivery_cycle: delivery_cycles(:mondays),
      started_on: "2023-01-01",
      ended_on: "2023-12-31",
      memberships_basket_complements_attributes: {
        "0" => { basket_complement_id: bread_id, quantity: 12 }
      })

    member.reload.assign_waiting_from_last_membership
    assert_nil member.waiting_basket_quantity
    assert_equal 9, member.members_basket_complements.first.quantity

    org(member_form_basket_quantity: true)
    member = members(:mary).reload
    member.assign_waiting_from_last_membership
    assert_equal 3, member.waiting_basket_quantity

    member.last_membership.update!(basket_quantity: 12)
    member = members(:mary).reload
    member.assign_waiting_from_last_membership
    assert_equal 9, member.waiting_basket_quantity
  end

  test "existing members_basket_complement above 9 stays valid on admin saves and membership creation" do
    travel_to "2024-05-01"
    member = members(:aria)
    complement = member.members_basket_complements.create!(
      basket_complement_id: bread_id,
      quantity: 12)

    assert_equal 12, complement.quantity
    assert member.update(note: "Admin update")

    membership = member.create_membership_from_waiting_request!
    assert_equal 12, membership.memberships_basket_complements.find_by!(basket_complement_id: bread_id).quantity
  end

  test "public members_basket_complement rejects quantities above 9" do
    member = build_member(
      public_create: true,
      waiting_basket_size: basket_sizes(:small),
      waiting_depot: depots(:farm),
      waiting_delivery_cycle: delivery_cycles(:mondays),
      members_basket_complements_attributes: {
        "0" => { basket_complement_id: bread_id, quantity: 10 }
      })

    assert_not member.valid?
    assert member.members_basket_complements.first.errors[:quantity].any?
  end

  private

  def culture_card
    @culture_card ||= PriceReductionCard.create!(
      names: { "en" => "Culture card" },
      require_name: true,
      require_number: true,
      require_expires_on: true)
  end

  def past_same_year_membership!(member, started_on: Date.new(2024, 4, 1), ended_on: Date.new(2024, 4, 28))
    membership = create_membership(
      member: member,
      basket_size: basket_sizes(:medium),
      depot: depots(:farm),
      delivery_cycle: delivery_cycles(:mondays),
      started_on: started_on,
      ended_on: ended_on)
    member.update_columns(
      state: "waiting",
      waiting_started_at: Time.current,
      waiting_basket_size_id: basket_sizes(:medium).id,
      waiting_depot_id: depots(:farm).id,
      waiting_delivery_cycle_id: delivery_cycles(:mondays).id,
      waiting_billing_year_division: 1)
    member.reload
    membership
  end
end
