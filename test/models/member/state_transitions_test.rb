# frozen_string_literal: true

require "test_helper"

class Member::StateTransitionsTest < ActiveSupport::TestCase
  def member_mail_delivery_count(action)
    MailDelivery.where(mailable_type: "Member", action: action).count
  end

  test "validate! sets state to waiting if waiting basket/depot" do
    admin = admins(:super)
    mail_templates(:member_validated).update!(active: true)
    mail_templates(:member_activated).update!(active: true)
    member = members(:aria)
    member.update!(state: "pending", validated_at: nil)

    assert_difference -> { member_mail_delivery_count("validated") }, 1 do
      assert_no_difference -> { member_mail_delivery_count("activated") } do
        assert_changes -> { member.state }, from: "pending", to: "waiting" do
          member.validate!(admin)
        end
      end
    end
    assert member.validated_at.present?
    assert_equal admin, member.validator
  end

  test "validate! sets default annual fee when pending member moves to waiting list" do
    admin = admins(:super)
    member = members(:aria)
    member.update!(state: "pending", validated_at: nil, annual_fee: nil)

    member.validate!(admin)

    assert member.reload.waiting?
    assert_equal 30, member.annual_fee
  end

  test "validate! clears annual fee when pending member moves to waiting list for support-only fees" do
    org(annual_fee_support_member_only: true)
    admin = admins(:super)
    member = members(:aria)
    member.update!(state: "pending", validated_at: nil, annual_fee: 30)

    member.validate!(admin)

    assert member.reload.waiting?
    assert_nil member.annual_fee
  end

  test "validate! creates membership directly when persisted waiting membership start date is set" do
    travel_to "2024-05-01"
    admin = admins(:super)
    mail_templates(:member_validated).update!(active: true)
    mail_templates(:member_activated).update!(active: true)
    member = members(:aria)
    member.update!(
      state: "pending",
      validated_at: nil,
      waiting_membership_started_on: Date.new(2024, 5, 6))
    member.reload
    existing_audit_ids = member.audits.pluck(:id)
    validated_membership = nil

    assert_difference -> { member_mail_delivery_count("activated") }, 1 do
      assert_no_difference -> { member_mail_delivery_count("validated") } do
        assert_difference "Membership.count", 1 do
          validated_membership = member.validate!(admin)
        end
      end
    end

    assert_nil member.waiting_membership_started_on

    membership = member.reload.memberships.order(:id).last
    assert_equal membership, validated_membership
    assert member.active?
    assert_equal Date.new(2024, 5, 6), membership.started_on
    assert_nil member.waiting_started_at
    assert_nil member.waiting_basket_size_id
    assert_nil member.waiting_depot_id
    assert_nil member.waiting_delivery_cycle_id

    state_changes = member.audits.where.not(id: existing_audit_ids).filter_map { |audit|
      audit.audited_changes["state"]
    }
    refute_includes state_changes, [ "pending", "waiting" ]
  end

  test "validate! creates membership directly when waiting list is disabled" do
    travel_to "2024-05-01"
    org(features: Current.org.features - [ :waiting_list ])
    admin = admins(:super)
    member = members(:aria)
    member.update!(
      state: "pending",
      validated_at: nil,
      waiting_membership_started_on: Date.new(2024, 5, 13))

    assert_difference "Membership.count", 1 do
      member.validate!(admin)
    end

    membership = member.reload.memberships.order(:id).last
    assert member.active?
    assert_equal Date.new(2024, 5, 13), membership.started_on
  end

  test "validate! creates membership from selected delivery cycle when waiting list is disabled" do
    travel_to "2024-05-01"
    org(features: Current.org.features - [ :waiting_list ])
    admin = admins(:super)
    mail_templates(:member_validated).update!(active: true)
    mail_templates(:member_activated).update!(active: true)
    member = members(:aria)
    member.update!(state: "pending", validated_at: nil)

    assert_difference -> { member_mail_delivery_count("activated") }, 1 do
      assert_no_difference -> { member_mail_delivery_count("validated") } do
        assert_difference "Membership.count", 1 do
          member.validate!(admin)
        end
      end
    end

    membership = member.reload.memberships.order(:id).last
    assert member.active?
    assert_equal Date.new(2024, 5, 1), membership.started_on
  end

  test "validate! creates membership starting on next fiscal year start when waiting list is disabled" do
    travel_to "2024-12-30"
    Current.reset
    org(features: Current.org.features - [ :waiting_list ])
    admin = admins(:super)
    member = members(:aria)
    member.update!(state: "pending", validated_at: nil)

    assert_difference "Membership.count", 1 do
      member.validate!(admin)
    end

    membership = member.reload.memberships.order(:id).last
    assert member.active?
    assert_equal Date.new(2025, 1, 1), membership.started_on
    assert_equal Date.new(2025, 12, 31), membership.ended_on
  end

  test "validate! rolls back direct creation when membership request is incomplete" do
    travel_to "2024-05-01"
    org(features: Current.org.features - [ :waiting_list ])
    admin = admins(:super)
    member = members(:aria)
    member.update_columns(
      state: "pending",
      validated_at: nil,
      waiting_depot_id: nil,
      waiting_delivery_cycle_id: nil)

    assert_no_difference "Membership.count" do
      assert_raises(ActiveRecord::RecordInvalid) { member.validate!(admin) }
    end
    assert member.reload.pending?
    assert_nil member.validated_at
  end

  test "validate! rolls back direct creation when selected delivery cycle has no upcoming delivery" do
    travel_to "2026-01-01"
    org(features: Current.org.features - [ :waiting_list ])
    admin = admins(:super)
    member = members(:aria)
    member.update!(state: "pending", validated_at: nil)

    error = nil
    assert_no_difference "Membership.count" do
      error = assert_raises(ActiveRecord::RecordInvalid) { member.validate!(admin) }
    end
    assert_includes error.record.errors[:waiting_delivery_cycle], "has no upcoming delivery"
    assert member.reload.pending?
    assert_nil member.validated_at
  end

  test "validate! sets state to active if shop depot is set" do
    org(features: Current.org.features | [ :shop ])
    admin = admins(:super)
    mail_templates(:member_validated).update!(active: true)
    mail_templates(:member_shop_depot_activated).update!(active: true)
    member = members(:aria)
    member.update!(
      state: "pending",
      validated_at: nil,
      waiting_basket_size: nil,
      waiting_depot: nil,
      waiting_delivery_cycle: nil,
      waiting_basket_price_extra: nil,
      waiting_activity_participations_demanded_annually: nil,
      waiting_billing_year_division: nil,
      shop_depot: depots(:farm))

    assert_difference -> { member_mail_delivery_count("shop_depot_activated") }, 1 do
      assert_no_difference -> { member_mail_delivery_count("validated") } do
        assert_changes -> { member.state }, from: "pending", to: "active" do
          member.validate!(admin)
        end
      end
    end
    assert member.validated_at.present?
    assert_equal admin, member.validator
  end

  test "validate! sets state to support if annual_fee is present" do
    admin = admins(:super)
    member = members(:aria)
    member.update!(
      state: "pending",
      validated_at: nil,
      waiting_basket_size: nil,
      waiting_depot: nil,
      waiting_delivery_cycle: nil,
      waiting_basket_price_extra: nil,
      waiting_activity_participations_demanded_annually: nil,
      waiting_billing_year_division: nil,
      annual_fee: 30)
    assert_changes -> { member.state }, from: "pending", to: "support" do
      member.validate!(admin)
    end
    assert member.validated_at.present?
    assert_equal admin, member.validator
  end

  test "validate! sets state to support for support-only registration" do
    admin = admins(:super)
    member = members(:aria)
    member.update!(
      state: "pending",
      validated_at: nil,
      waiting_basket_size_id: 0,
      waiting_depot: nil,
      waiting_delivery_cycle: nil,
      waiting_basket_price_extra: nil,
      waiting_activity_participations_demanded_annually: nil,
      waiting_billing_year_division: nil,
      annual_fee: 30)

    mail_templates(:member_validated).update!(active: true)
    mail_templates(:member_activated).update!(active: true)

    assert_not member.membership_request?
    assert_difference -> { member_mail_delivery_count("validated") }, 1 do
      assert_no_difference -> { member_mail_delivery_count("activated") } do
        assert_no_difference "Membership.count" do
          assert_changes -> { member.state }, from: "pending", to: "support" do
            member.validate!(admin)
          end
        end
      end
    end
    assert_nil member.reload.waiting_basket_size_id
    assert member.validated_at.present?
    assert_equal admin, member.validator
  end

  test "validate! sets state to support if annual_fee is zero" do
    admin = admins(:super)
    member = members(:aria)
    member.update!(
      state: "pending",
      validated_at: nil,
      waiting_basket_size: nil,
      waiting_depot: nil,
      waiting_delivery_cycle: nil,
      waiting_basket_price_extra: nil,
      waiting_activity_participations_demanded_annually: nil,
      waiting_billing_year_division: nil,
      annual_fee: 0)
    assert_changes -> { member.state }, from: "pending", to: "support" do
      member.validate!(admin)
    end
    assert member.validated_at.present?
    assert_equal admin, member.validator
  end

  test "validate! sets state to inactive if annual_fee is not present" do
    admin = admins(:super)
    member = members(:aria)
    member.update!(
      state: "pending",
      validated_at: nil,
      waiting_basket_size: nil,
      waiting_depot: nil,
      waiting_delivery_cycle: nil,
      waiting_basket_price_extra: nil,
      waiting_activity_participations_demanded_annually: nil,
      waiting_billing_year_division: nil,
      annual_fee: nil)
    assert_changes -> { member.state }, from: "pending", to: "inactive" do
      member.validate!(admin)
    end
    assert member.validated_at.present?
    assert_equal admin, member.validator
  end

  test "validate! sets state to support if desired_shares_number is present" do
    org(annual_fee: nil, share_price: 100, shares_number: 1)
    admin = admins(:super)
    member = members(:aria)
    member.update!(
      state: "pending",
      validated_at: nil,
      waiting_basket_size: nil,
      waiting_depot: nil,
      waiting_delivery_cycle: nil,
      waiting_basket_price_extra: nil,
      waiting_activity_participations_demanded_annually: nil,
      waiting_billing_year_division: nil,
      desired_shares_number: 30)
    assert_changes -> { member.state }, from: "pending", to: "support" do
      member.validate!(admin)
    end
    assert member.validated_at.present?
    assert_equal admin, member.validator
  end

  test "validate! raises if not pending" do
    admin = admins(:super)
    member = members(:john)
    assert_raises(InvalidTransitionError) { member.validate!(admin) }
  end

  test "extending a past membership to today activates a waiting member and clears the request" do
    travel_to "2024-05-01"
    member = members(:aria)
    membership = past_ended_membership!(member)

    membership.update!(ended_on: Date.new(2024, 6, 3))

    member.reload
    assert member.active?
    assert_nil member.waiting_basket_size_id
    assert_nil member.waiting_depot_id
    assert_nil member.waiting_delivery_cycle_id
    assert_nil member.waiting_membership_started_on
    assert_nil member.waiting_started_at
  end

  test "editing a still-ended membership leaves the waiting member and request" do
    travel_to "2024-05-01"
    member = members(:aria)
    membership = past_ended_membership!(member)

    membership.update!(basket_price_extra: 1)

    member.reload
    assert member.waiting?
    assert_equal basket_sizes(:medium).id, member.waiting_basket_size_id
    assert_equal depots(:farm).id, member.waiting_depot_id
  end

  test "extending a membership but leaving it in the past does not activate" do
    travel_to "2024-05-01"
    member = members(:aria)
    membership = past_ended_membership!(member)

    membership.update!(ended_on: Date.new(2024, 4, 28))

    assert member.reload.waiting?
  end

  test "shop depot activation leaves the waiting request" do
    member = members(:aria)
    member.update_columns(shop_depot_id: depots(:farm).id)

    member.activate!

    member.reload
    assert member.active?
    assert_equal basket_sizes(:medium).id, member.waiting_basket_size_id
    assert_equal depots(:farm).id, member.waiting_depot_id
  end

  test "review_active_state! activates new active member" do
    member = members(:john)
    member.update_column(:state, "inactive")

    travel_to "2023-01-01"
    assert_changes -> { member.state }, from: "inactive", to: "active" do
      member.review_active_state!
    end
  end

  test "review_active_state! activates new inactive member with shop_depot" do
    member = members(:mary)
    member.update_column(:shop_depot_id, depots(:farm).id)
    assert_changes -> { member.state }, from: "inactive", to: "active" do
      member.review_active_state!
    end
  end

  test "review_active_state! deactivates old active member" do
    member = members(:john)
    travel_to "2026-01-01"
    assert_changes -> { member.state }, from: "active", to: "inactive" do
      member.review_active_state!
    end
  end

  test "review_active_state! sets state to support when membership.renewal_annual_fee is present" do
    member = members(:john)
    memberships(:john_future).cancel!(renewal_annual_fee: "1")
    travel_to "2026-01-01"
    assert_changes -> { member.state }, from: "active", to: "support" do
      member.review_active_state!
    end
    assert_equal 30, member.annual_fee
  end

  test "review_active_state! sets state to support when user still has shares" do
    org(features: (Current.org.features - [ :annual_fee ]) | [ :shares ], share_price: 100, shares_number: 1, annual_fee: nil)
    member = members(:john)
    member.update_columns(existing_shares_number: 1)
    assert_equal 1, member.shares_number

    travel_to "2026-01-01"
    assert_changes -> { member.state }, from: "active", to: "support" do
      member.review_active_state!
    end
  end

  test "review_active_state! sets state to inactive and desired_shares_number to 0 when membership ended" do
    org(features: (Current.org.features - [ :annual_fee ]) | [ :shares ], share_price: 100, shares_number: 1, annual_fee: nil)
    member = members(:john)
    member.update_columns(desired_shares_number: 1)

    travel_to "2026-01-01"
    assert_changes -> { member.state }, from: "active", to: "inactive" do
      member.review_active_state!
    end
    assert_equal 0, member.desired_shares_number
    assert_nil member.annual_fee
    assert_equal 0, member.shares_number
  end

  test "activate! activates new active member and sent member-activated email" do
    travel_to "2024-01-01"
    mail_templates(:member_activated).update!(active: true)
    member = members(:john)
    member.update_columns(state: "inactive", activated_at: nil, annual_fee: nil)

    assert_difference "MemberMailer.deliveries.size" do
      perform_enqueued_jobs { member.activate! }
    end

    assert_equal 30, member.annual_fee
    assert member.activated_at?
    mail = MemberMailer.deliveries.last
    assert_equal "Welcome!", mail.subject
  end

  test "activate! when annual_fee_support_member_only is true" do
    travel_to "2024-01-01"
    org(annual_fee_support_member_only: true)
    member = members(:john)
    member.update_columns(state: "inactive", activated_at: nil, annual_fee: nil)

    assert_no_changes -> { member.reload.annual_fee } do
      perform_enqueued_jobs { member.activate! }
    end

    assert member.activated_at?
  end

  test "activate! sends shop-depot-activated email without membership" do
    travel_to "2024-01-01"
    org(features: [ :shop ])
    mail_templates(:member_activated).update!(active: true)
    mail_templates(:member_shop_depot_activated).update!(active: true)
    member = members(:mary)
    member.update_columns(
      shop_depot_id: depots(:farm).id,
      activated_at: nil,
      annual_fee: nil)

    assert_difference "MemberMailer.deliveries.size" do
      perform_enqueued_jobs { member.activate! }
    end

    assert member.activated_at?
    mail = MemberMailer.deliveries.last
    assert_equal "Your shop access is active!", mail.subject
  end

  test "activate! does not send shop-depot-activated email when shop feature is disabled" do
    travel_to "2024-01-01"
    org(features: [])
    mail_templates(:member_shop_depot_activated).update!(active: true)
    member = members(:mary)
    member.update_columns(
      shop_depot_id: depots(:farm).id,
      activated_at: nil,
      annual_fee: nil)

    assert_no_difference "MemberMailer.deliveries.size" do
      perform_enqueued_jobs { member.activate! }
    end

    assert member.activated_at?
  end

  test "activate! activates previously active member" do
    travel_to "2024-01-01"
    mail_templates(:member_activated).update!(active: true)
    member = members(:john)
    member.update_columns(state: "inactive", activated_at: 1.year.ago)

    assert_difference "MemberMailer.deliveries.size" do
      perform_enqueued_jobs { member.activate! }
    end

    assert member.activated_at?
    mail = MemberMailer.deliveries.last
    assert_equal "Welcome!", mail.subject
  end

  test "can_resend_welcome_email? requires a recent welcome and no member login" do
    travel_to "2024-05-01"
    mail_templates(:member_activated).update!(active: true)
    member = members(:jane)
    member.update_columns(activated_at: Time.current)

    assert member.can_resend_welcome_email?

    member.update_columns(activated_at: 3.weeks.ago)
    assert_not member.can_resend_welcome_email?

    member.update_columns(activated_at: Time.current)
    create_session(member, admin: admins(:super))
    assert member.reload.can_resend_welcome_email?

    create_session(member)
    assert_not member.reload.can_resend_welcome_email?
  end

  test "activate! previously active member (recent)" do
    travel_to "2024-01-01"
    mail_templates(:member_activated).update!(active: true)
    member = members(:john)
    member.update_columns(state: "inactive", activated_at: 1.day.ago)

    assert_no_difference "MemberMailer.deliveries.size" do
      perform_enqueued_jobs { member.activate! }
    end

    assert member.activated_at?
  end

  test "deactivate! sets state to inactive and clears waiting membership attributes, annual_fee, and shop_depot" do
    member = members(:martha)
    member.update!(
      shop_depot: depots(:farm),
      waiting_basket_size: basket_sizes(:small),
      waiting_depot: depots(:farm),
      waiting_delivery_cycle: delivery_cycles(:mondays),
      waiting_basket_price_extra: 1,
      waiting_activity_participations_demanded_annually: 2,
      waiting_billing_year_division: 1,
      waiting_basket_complement_ids: [ bread_id ],
      waiting_alternative_depot_ids: [ depots(:bakery).id ])

    assert_changes -> { member.state }, from: "active", to: "inactive" do
      member.deactivate!
    end
    assert_nil member.waiting_started_at
    assert_nil member.waiting_basket_size_id
    assert_nil member.waiting_depot_id
    assert_nil member.waiting_delivery_cycle_id
    assert_nil member.waiting_basket_price_extra
    assert_nil member.waiting_activity_participations_demanded_annually
    assert_nil member.waiting_billing_year_division
    assert_empty member.waiting_basket_complement_ids
    assert_empty member.waiting_alternative_depot_ids
    assert_nil member.annual_fee
    assert_nil member.shop_depot
  end

  test "deactivate! sets state to inactive and clears annual_fee" do
    member = members(:martha)

    assert_changes -> { member.state }, from: "support", to: "inactive" do
      member.deactivate!
    end
    assert_nil member.annual_fee
  end

  test "deactivate! sets state to inactive when membership ended" do
    member = members(:john)
    travel_to "2026-01-01"
    assert_changes -> { member.state }, from: "active", to: "inactive" do
      member.deactivate!
    end
    assert_nil member.annual_fee
  end

  test "deactivate! raises if current membership" do
    travel_to "2024-01-01"
    member = members(:john)
    assert_raises(InvalidTransitionError) { member.deactivate! }
  end

  test "deactivate! support member with shares" do
    org(features: (Current.org.features - [ :annual_fee ]) | [ :shares ], share_price: 100, shares_number: 1, annual_fee: nil)
    member = members(:martha)
    member.update!(existing_shares_number: 2)
    assert_changes -> { member.state }, from: "support", to: "inactive" do
      member.deactivate!
    end
    assert_equal 0, member.desired_shares_number
    assert_equal(-2, member.required_shares_number)
  end

  test "deactivate! support member with only desired shares" do
    org(features: (Current.org.features - [ :annual_fee ]) | [ :shares ], share_price: 100, shares_number: 1, annual_fee: nil)
    member = members(:martha)
    member.update!(desired_shares_number: 2)
    assert_changes -> { member.state }, from: "support", to: "inactive" do
      member.deactivate!
    end
    assert_equal 0, member.desired_shares_number
    assert_equal 0, member.required_shares_number
  end

  test "setting annual_fee to zero on inactive member moves to support" do
    member = members(:mary)
    assert member.inactive?
    member.update!(annual_fee: 0)
    assert member.support?
    assert_equal 0, member.annual_fee
  end

  test "support member with zero annual_fee stays support when editing other fields" do
    member = members(:mary)
    member.update!(annual_fee: 0)
    assert member.support?
    member.update!(note: "updated note")
    assert member.support?
    assert_equal 0, member.annual_fee
  end

  test "deactivate! support member with zero annual_fee" do
    member = members(:mary)
    member.update!(annual_fee: 0)
    assert member.support?
    assert_changes -> { member.state }, from: "support", to: "inactive" do
      member.deactivate!
    end
    assert_nil member.annual_fee
  end

  test "clearing annual_fee on support member with zero fee moves to inactive" do
    member = members(:mary)
    member.update!(annual_fee: 0)
    assert member.support?
    member.update!(annual_fee: nil)
    assert member.inactive?
    assert_nil member.annual_fee
  end

  test "can_deactivate? returns true for waiting member" do
    member = members(:aria)
    assert member.can_deactivate?
  end

  test "can_deactivate? returns true for support member" do
    member = members(:martha)
    assert member.can_deactivate?
  end

  test "can_deactivate? returns false for inactive member" do
    member = members(:mary)
    assert_not member.can_deactivate?
  end

  test "reject! restores an active shop-depot member without clearing shop depot or sending emails" do
    travel_to "2024-05-01"
    org(features: Current.org.features | [ :shop ])
    mail_templates(:member_validated).update!(active: true)
    mail_templates(:member_activated).update!(active: true)
    mail_templates(:member_shop_depot_activated).update!(active: true)

    member = members(:mary)
    member.update!(
      shop_depot: depots(:farm),
      shop_delivery_cycle: delivery_cycles(:mondays))
    original_activated_at = 2.months.ago.change(usec: 0)
    member.update_columns(activated_at: original_activated_at)
    perform_enqueued_jobs
    MemberMailer.deliveries.clear

    promotion = Promotion.create!(name: "Welcome", amount: 15)
    registration = MemberRegistration.new(member, {
      waiting_basket_size_id: basket_sizes(:small).id,
      waiting_depot_id: depots(:bakery).id,
      waiting_delivery_cycle_id: delivery_cycles(:thursdays).id,
      waiting_billing_year_division: 1
    }, promotion: promotion)
    assert registration.save
    member.reload
    claim = member.promotion_claims.last
    assert_not claim.voided?

    assert member.pending?
    assert member.can_reject?
    assert_not member.can_deactivate?
    assert_raises(InvalidTransitionError) { member.deactivate! }

    assert_no_difference -> { MailDelivery.where(mailable_type: "Member").count } do
      assert_changes -> { member.state }, from: "pending", to: "active" do
        member.reject!
      end
    end

    member.reload
    assert member.active?
    assert_equal depots(:farm).id, member.shop_depot_id
    assert_equal delivery_cycles(:mondays).id, member.shop_delivery_cycle_id
    assert_equal original_activated_at, member.activated_at
    assert_nil member.waiting_basket_size_id
    assert_nil member.waiting_depot_id
    assert_nil member.waiting_delivery_cycle_id
    assert_nil member.waiting_billing_year_division
    assert_nil member.waiting_started_at
    assert_nil member.waiting_promotion_id
    assert claim.reload.voided?
    assert member.can_deactivate?
  end

  test "reject! raises for brand-new pending members" do
    membership_signup = create_member(
      state: "pending",
      waiting_basket_size: basket_sizes(:small),
      waiting_depot: depots(:farm))
    assert_not membership_signup.can_reject?
    assert_raises(InvalidTransitionError) { membership_signup.reject! }

    shop_signup = create_member(
      state: "pending",
      shop_depot: depots(:farm),
      waiting_basket_size: nil,
      waiting_depot: nil)
    assert_not shop_signup.can_reject?
    assert_raises(InvalidTransitionError) { shop_signup.reject! }
  end

  test "validate! without start date on pending shop-depot re-registration activates and keeps shop depot and waiting request without shop email" do
    travel_to "2024-05-01"
    org(features: Current.org.features | [ :shop ])
    admin = admins(:super)
    mail_templates(:member_validated).update!(active: true)
    mail_templates(:member_activated).update!(active: true)
    mail_templates(:member_shop_depot_activated).update!(active: true)

    member = members(:mary)
    member.update!(
      shop_depot: depots(:farm),
      shop_delivery_cycle: delivery_cycles(:mondays))
    original_activated_at = 2.months.ago.change(usec: 0)
    member.update_columns(activated_at: original_activated_at)
    perform_enqueued_jobs

    assert MemberRegistration.new(member, {
      waiting_basket_size_id: basket_sizes(:small).id,
      waiting_depot_id: depots(:bakery).id,
      waiting_delivery_cycle_id: delivery_cycles(:thursdays).id,
      waiting_billing_year_division: 1
    }).save
    member.reload

    assert_difference -> { member_mail_delivery_count("validated") }, 1 do
      assert_no_difference -> { member_mail_delivery_count("shop_depot_activated") } do
        assert_no_difference -> { member_mail_delivery_count("activated") } do
          assert_changes -> { member.state }, from: "pending", to: "active" do
            member.validate!(admin)
          end
        end
      end
    end

    member.reload
    assert member.active?
    assert_equal depots(:farm).id, member.shop_depot_id
    assert_equal delivery_cycles(:mondays).id, member.shop_delivery_cycle_id
    assert_equal original_activated_at, member.activated_at
    assert_equal basket_sizes(:small).id, member.waiting_basket_size_id
    assert_equal depots(:bakery).id, member.waiting_depot_id
    assert_equal delivery_cycles(:thursdays).id, member.waiting_delivery_cycle_id
    assert member.waiting_started_at.present?
    assert_equal admin, member.validator
    assert member.validated_at.present?
  end

  test "validate! with direct membership on pending shop-depot re-registration creates membership and sends member_activated only" do
    travel_to "2024-05-01"
    org(features: Current.org.features | [ :shop ])
    admin = admins(:super)
    mail_templates(:member_validated).update!(active: true)
    mail_templates(:member_activated).update!(active: true)
    mail_templates(:member_shop_depot_activated).update!(active: true)

    member = members(:mary)
    member.update!(shop_depot: depots(:farm))
    member.update_columns(activated_at: 2.months.ago)
    perform_enqueued_jobs

    assert MemberRegistration.new(member, {
      waiting_basket_size_id: basket_sizes(:small).id,
      waiting_depot_id: depots(:farm).id,
      waiting_delivery_cycle_id: delivery_cycles(:mondays).id,
      waiting_billing_year_division: 1
    }).save
    member.update!(waiting_membership_started_on: Date.new(2024, 5, 6))
    member.reload

    assert_difference -> { member_mail_delivery_count("activated") }, 1 do
      assert_no_difference -> { member_mail_delivery_count("shop_depot_activated") } do
        assert_no_difference -> { member_mail_delivery_count("validated") } do
          assert_difference "Membership.count", 1 do
            member.validate!(admin)
          end
        end
      end
    end

    member.reload
    assert member.active?
    assert_nil member.waiting_basket_size_id
    assert_nil member.waiting_depot_id
    assert member.current_or_future_membership.present?
  end

  test "activating an active shop-depot waiting member creates membership, clears waiting request, and sends member_activated" do
    travel_to "2024-05-01"
    org(features: Current.org.features | [ :shop ])
    admin = admins(:super)
    mail_templates(:member_validated).update!(active: true)
    mail_templates(:member_activated).update!(active: true)
    mail_templates(:member_shop_depot_activated).update!(active: true)

    member = members(:mary)
    member.update!(shop_depot: depots(:farm))
    member.update_columns(activated_at: 2.months.ago)
    perform_enqueued_jobs

    assert MemberRegistration.new(member, {
      waiting_basket_size_id: basket_sizes(:small).id,
      waiting_depot_id: depots(:bakery).id,
      waiting_delivery_cycle_id: delivery_cycles(:thursdays).id,
      waiting_billing_year_division: 1
    }).save
    member.reload.validate!(admin)
    member.reload

    assert member.active?
    assert member.waiting_for_membership?
    assert member.can_create_membership?

    membership = nil
    assert_difference -> { member_mail_delivery_count("activated") }, 1 do
      assert_no_difference -> { member_mail_delivery_count("shop_depot_activated") } do
        assert_difference "Membership.count", 1 do
          membership = member.create_membership_from_waiting_request!
        end
      end
    end

    member.reload
    assert member.active?
    assert_not member.waiting_for_membership?
    assert_not_includes Member.waiting, member
    assert_equal membership, member.current_or_future_membership
    assert_nil member.waiting_started_at
    assert_nil member.waiting_basket_size_id
    assert_nil member.waiting_depot_id
    assert_nil member.waiting_delivery_cycle_id
    assert_equal basket_sizes(:small).id, membership.basket_size_id
    assert_equal depots(:bakery).id, membership.depot_id
  end

  test "removing shop_depot from an active shop-depot waiting member transitions them to waiting state" do
    travel_to "2024-05-01"
    org(features: Current.org.features | [ :shop ])
    member = members(:mary)
    member.update!(shop_depot: depots(:farm))

    assert MemberRegistration.new(member, {
      waiting_basket_size_id: basket_sizes(:small).id,
      waiting_depot_id: depots(:bakery).id,
      waiting_delivery_cycle_id: delivery_cycles(:thursdays).id,
      waiting_billing_year_division: 1
    }).save
    member.reload.validate!(admins(:super))
    member.reload
    started_at = member.waiting_started_at

    assert_changes -> { member.state }, from: "active", to: "waiting" do
      member.update!(shop_depot: nil)
    end

    member.reload
    assert member.waiting?
    assert member.waiting_for_membership?
    assert_includes Member.waiting, member
    assert_equal started_at, member.waiting_started_at
    assert_equal basket_sizes(:small).id, member.waiting_basket_size_id
    assert_equal depots(:bakery).id, member.waiting_depot_id
  end

  test "extending a past membership to today clears the waiting request for an active shop-depot waiting member" do
    travel_to "2024-05-01"
    org(features: Current.org.features | [ :shop ])
    member = members(:mary)
    membership = past_ended_membership!(member)
    member.update_columns(
      state: "active",
      shop_depot_id: depots(:farm).id)
    member.reload

    assert member.waiting_for_membership?

    membership.update!(ended_on: Date.new(2024, 6, 3))

    member.reload
    assert member.active?
    assert_not member.waiting_for_membership?
    assert_nil member.waiting_started_at
    assert_nil member.waiting_basket_size_id
    assert_nil member.waiting_depot_id
  end

  private

  def past_ended_membership!(member)
    membership = create_membership(
      member: member,
      basket_size: basket_sizes(:medium),
      depot: depots(:farm),
      delivery_cycle: delivery_cycles(:mondays),
      started_on: Date.new(2024, 4, 1),
      ended_on: Date.new(2024, 4, 21))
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
