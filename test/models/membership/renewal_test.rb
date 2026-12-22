# frozen_string_literal: true

require "test_helper"

class Membership::RenewalTest < ActiveSupport::TestCase
  test "sets renew to true on create and false on update" do
    travel_to "2024-01-01"
    membership = create_membership(ended_on: "2024-12-31")
    assert membership.renew

    membership.reload
    membership.update!(ended_on: "2024-12-30")
    assert_not membership.renew
  end

  test "sets renew to false on create and true on update" do
    travel_to "2024-01-01"
    membership = create_membership(ended_on: "2024-12-30")
    assert_not membership.renew

    membership.reload
    membership.update!(ended_on: "2024-12-31")
    assert membership.renew
  end

  test "sets renew to false when changed manually" do
    travel_to "2024-01-01"
    membership = create_membership(ended_on: "2024-12-31")
    assert membership.renew

    membership.reload
    membership.update!(renew: false)
    assert_not membership.renew
  end

  test "prevents date modification when renewed" do
    travel_to "2024-01-01"
    membership = memberships(:john)
    membership.renewed_at = Time.current
    membership.ended_on = "2024-12-15"

    assert_not membership.valid?
    assert_includes membership.errors[:ended_on], "Membership already renewed"
  end

  test "mark_renewal_as_pending! sets renew to true when previously canceled" do
    travel_to "2024-01-01"
    membership = memberships(:jane)
    membership.cancel!(renewal_annual_fee: true)

    assert_changes -> { membership.reload.renew }, from: false, to: true do
      membership.mark_renewal_as_pending!
    end

    assert_equal :renewal_pending, membership.renewal_state
    assert_nil membership.reload.renewal_annual_fee
  end

  test "open_renewal! requires future deliveries to be present" do
    travel_to "2025-01-01"
    mail_templates(:membership_renewal).update!(active: true)
    membership = memberships(:john_future)

    assert_raises(MembershipRenewal::MissingDeliveriesError) do
      membership.open_renewal!
    end
  end

  test "open_renewal! raises when no visible depot has deliveries in the renewal year" do
    travel_to "2024-01-01"
    mail_templates(:membership_renewal).update!(active: true)
    membership = assign_depot_without_renewal_year_deliveries!(memberships(:jane))
    hide_other_depots!(membership.depot)

    error = assert_raises(MembershipRenewal::MissingDeliveriesError) do
      membership.open_renewal!
    end

    assert_equal missing_form_deliveries_message(membership), error.message
    assert_nil membership.reload.renewal_opened_at
  end

  test "open_renewal! opens when the current depot is empty but another visible depot has deliveries" do
    travel_to "2024-01-01"
    mail_templates(:membership_renewal).update!(active: true)
    membership = assign_depot_without_renewal_year_deliveries!(memberships(:jane))

    assert_nil membership.delivery_cycle_for_renewal
    assert membership.renewal_form_has_deliveries?

    membership.open_renewal!
    perform_enqueued_jobs

    assert membership.reload.renewal_opened_at
  end

  test "renew! raises when the depot has no deliveries in the renewal year" do
    travel_to "2024-01-01"
    membership = assign_depot_without_renewal_year_deliveries!(memberships(:jane))

    error = assert_raises(MembershipRenewal::MissingDeliveriesError) do
      membership.renew!
    end

    assert_equal missing_depot_deliveries_message(membership), error.message
    assert_not membership.reload.renewed?
  end

  test "member_can_decide_renewal? allows late renewal until the new FY has past deliveries" do
    travel_to "2024-11-01"
    membership = memberships(:jane)
    membership.touch(:renewal_opened_at)

    assert membership.renewal_opened?
    assert membership.member_can_decide_renewal?

    travel_to "2025-01-05"
    Current.reset
    membership.reload
    assert membership.renewal_opened?
    assert membership.member_can_decide_renewal?

    travel_to "2025-04-11"
    Current.reset
    membership.reload
    assert membership.renewal_opened?
    assert_not membership.member_can_decide_renewal?
  end

  test "open_renewal! sets renewal_opened_at and sends member-renewal email template" do
    travel_to "2024-01-01"
    mail_templates(:membership_renewal).update!(active: true)
    membership = memberships(:jane)

    assert_difference -> { MembershipMailer.deliveries.size }, 1 do
      assert_changes -> { membership.reload.renewal_opened_at }, from: nil do
        membership.open_renewal!
        perform_enqueued_jobs
      end
    end

    assert membership.renewal_opened?
    mail = MembershipMailer.deliveries.last
    assert_equal "Renew your membership", mail.subject
  end

  test "renew sets renewal_note attrs" do
    travel_to "2024-01-01"
    membership = memberships(:jane)

    assert_difference -> { Membership.count } do
      membership.renew!(renewal_note: "I am very happy")
    end

    membership.reload
    assert membership.renewed?
    assert_equal "I am very happy", membership.renewal_note
  end

  test "renew! succeeds when member has two memberships in the same fiscal year" do
    travel_to "2024-01-01"
    org(fiscal_year_start_month: 5)
    Current.reset
    member = create_member
    earlier = create_membership(
      member: member,
      started_on: "2024-01-01",
      ended_on: "2024-04-15")
    later = create_membership(
      member: member,
      started_on: "2024-05-01",
      ended_on: "2024-12-31")
    org(fiscal_year_start_month: 1)
    Current.reset
    later.update_column(:renew, true)
    later.reload

    assert_not earlier.renew?
    assert_not later.valid?
    assert_includes later.errors[:member], "has already been taken"

    new_membership = nil
    assert_difference -> { Membership.count }, 1 do
      new_membership = later.renew!(renewal_note: "See you next year")
    end

    assert_equal Date.new(2025, 1, 1), new_membership.started_on
    assert_equal Date.new(2025, 12, 31), new_membership.ended_on
    assert later.reload.renewed?
    assert_equal "See you next year", later.renewal_note
    assert_not earlier.reload.renewed?
  end

  test "mark_renewal_as_pending! succeeds when member has two memberships in the same fiscal year" do
    travel_to "2024-01-01"
    org(fiscal_year_start_month: 5)
    Current.reset
    member = create_member
    create_membership(
      member: member,
      started_on: "2024-01-01",
      ended_on: "2024-04-15")
    later = create_membership(
      member: member,
      started_on: "2024-05-01",
      ended_on: "2024-12-31")
    org(fiscal_year_start_month: 1)
    Current.reset
    later.update_columns(renew: false, renewal_annual_fee: 30)
    later.reload

    assert_not later.valid?
    assert_includes later.errors[:member], "has already been taken"

    assert_changes -> { later.reload.renew }, from: false, to: true do
      later.mark_renewal_as_pending!
    end
    assert_equal :renewal_pending, later.renewal_state
    assert_nil later.reload.renewal_annual_fee
  end

  test "cancel sets the membership renew to false" do
    travel_to "2024-01-01"
    membership = memberships(:jane)
    membership.update_column(:renewal_opened_at, Time.current)

    assert_no_difference -> { Membership.count } do
      membership.cancel!
    end

    membership.reload
    assert membership.canceled?
    assert_not membership.renew
    assert_nil membership.renewal_opened_at
    assert_nil membership.renewed_at
  end

  test "cancel cancels the membership with a renewal_note" do
    travel_to "2024-01-01"
    membership = memberships(:jane)

    assert_no_difference -> { Membership.count } do
      membership.cancel!(renewal_note: "I am not happy")
    end

    membership.reload
    assert membership.canceled?
    assert_equal "I am not happy", membership.renewal_note
  end

  test "cancel cancels the membership with a renewal_annual_fee" do
    travel_to "2024-01-01"
    membership = memberships(:jane)

    assert_no_difference -> { Membership.count } do
      membership.cancel!(renewal_annual_fee: "1")
    end

    membership.reload
    assert membership.canceled?
    assert_equal 30, membership.renewal_annual_fee
  end

  test "creating a new membership marks previous year's membership as renewed" do
    travel_to "2024-01-01"
    membership = memberships(:jane)
    membership.update!(renew: true, renewal_opened_at: 1.year.ago)

    travel_to "2025-01-01"
    assert_changes -> { membership.reload.renewal_state }, from: :renewal_opened, to: :renewed do
      create_membership(member: members(:jane))
    end
  end

  test "destroying renewed membership clears previous membership's renewed_at" do
    travel_to "2024-01-01"
    membership = memberships(:john)
    renewed_membership = memberships(:john_future)

    assert_changes -> { membership.reload.renewed_at }, to: nil do
      renewed_membership.destroy!
    end
  end

  test "destroying renewed membership in new fiscal year cancels previous membership" do
    travel_to "2024-01-01"
    membership = memberships(:john)
    renewed_membership = memberships(:john_future)

    assert_changes -> { membership.reload.renewed_at }, to: nil do
      assert_changes -> { membership.reload.renew }, to: false do
        travel_to renewed_membership.started_on do
          renewed_membership.destroy!
        end
      end
    end
  end

  test "destroying renewed membership mid-year still clears previous membership's renewed_at" do
    travel_to "2024-01-01"
    membership = memberships(:john)
    renewed_membership = memberships(:john_future)

    # Simulate deleting the renewed membership mid-year (the bug scenario)
    travel_to "2025-06-15" do
      assert_changes -> { membership.reload.renewed_at }, to: nil do
        assert_changes -> { membership.reload.renew }, to: false do
          renewed_membership.destroy!
        end
      end
    end
  end

  test "destroying future membership keeps previous membership's renew flag true" do
    travel_to "2024-06-01"
    membership = memberships(:john)
    renewed_membership = memberships(:john_future)

    # Deleting a future year membership should keep renew: true
    assert_changes -> { membership.reload.renewed_at }, to: nil do
      assert_no_changes -> { membership.reload.renew } do
        renewed_membership.destroy!
      end
    end
    assert membership.reload.renew
  end

  test "destroying membership does nothing when previous membership was not renewed" do
    travel_to "2024-01-01"
    membership = memberships(:john)
    membership.update_columns(renewed_at: nil)
    renewed_membership = memberships(:john_future)

    assert_no_changes -> { membership.reload.renew } do
      renewed_membership.destroy!
    end
  end

  test "updating billing_year_division syncs to renewed membership" do
    travel_to "2024-01-01"
    membership = memberships(:john)
    renewed_membership = memberships(:john_future)

    assert_changes -> { renewed_membership.reload.billing_year_division }, from: 1, to: 4 do
      membership.update!(billing_year_division: 4)
    end
  end

  test "stale_open_renewals selects past-FY opened renewals including older leftovers" do
    travel_to "2025-04-11"
    Current.reset
    last_year = mark_open_renewal!(memberships(:jane))
    leftover = mark_open_renewal!(memberships(:john_past))
    current_year = mark_open_renewal!(memberships(:john_future))
    pending = memberships(:bob)
    renewed = memberships(:john)

    stale = Membership.stale_open_renewals

    assert_includes stale, last_year
    assert_includes stale, leftover
    assert_not_includes stale, current_year
    assert_not_includes stale, pending
    assert_not_includes stale, renewed
  end

  test "cancel_stale_open_renewals leaves late renewals open before the current year is delivering" do
    last_year = mark_open_renewal!(memberships(:jane))
    leftover = mark_open_renewal!(memberships(:john_past))
    current_year = mark_open_renewal!(memberships(:john_future))
    pending = memberships(:bob)
    renewed = memberships(:john)

    travel_to "2025-01-05"
    Current.reset
    assert_not Delivery.current_year_ongoing?

    Membership.cancel_stale_open_renewals

    assert last_year.reload.renewal_opened?
    assert leftover.reload.renewal_opened?
    assert current_year.reload.renewal_opened?
    assert_equal :renewal_pending, pending.reload.renewal_state
    assert renewed.reload.renewed?
  end

  test "cancel_stale_open_renewals cancels past-FY opened leftovers once the current year is delivering" do
    last_year = mark_open_renewal!(memberships(:jane))
    leftover = mark_open_renewal!(memberships(:john_past))
    current_year = mark_open_renewal!(memberships(:john_future))
    pending = memberships(:bob)
    renewed = memberships(:john)

    travel_to "2025-04-11"
    Current.reset
    assert Delivery.current_year_ongoing?

    assert_no_difference -> { MembershipMailer.deliveries.size } do
      assert_no_difference -> { AdminMailer.deliveries.size } do
        Membership.cancel_stale_open_renewals
        perform_enqueued_jobs
      end
    end

    last_year.reload
    leftover.reload
    assert last_year.canceled?
    assert leftover.canceled?
    assert_not last_year.renew
    assert_not leftover.renew
    assert_nil last_year.renewal_opened_at
    assert_nil leftover.renewal_opened_at
    assert current_year.reload.renewal_opened?
    assert_equal :renewal_pending, pending.reload.renewal_state
    assert renewed.reload.renewed?
  end

  test "cancel_stale_open_renewals cancels a past membership whose dates span two fiscal years and still processes the others" do
    invalid = mark_cross_fiscal_year_open_renewal!(memberships(:john_past))
    leftover = mark_open_renewal!(memberships(:jane))

    assert_not invalid.valid?
    assert_includes invalid.errors[:started_on], "must be in the same fiscal year"
    assert_includes invalid.errors[:ended_on], "must be in the same fiscal year"
    assert_raises(ActiveRecord::RecordInvalid) { invalid.cancel! }

    travel_to "2025-04-11"
    Current.reset
    assert Delivery.current_year_ongoing?

    Membership.cancel_stale_open_renewals

    invalid.reload
    leftover.reload
    assert invalid.canceled?
    assert leftover.canceled?
    assert_not invalid.renew
    assert_nil invalid.renewal_opened_at
  end

  test "cancel! raises on an already renewed membership" do
    travel_to "2024-05-01"
    membership = memberships(:john)

    assert_no_difference -> { Membership.count } do
      error = assert_raises(RuntimeError) { membership.cancel! }
      assert_equal "cannot cancel an already renewed membership", error.message
    end

    assert membership.reload.renewed?
    assert Membership.exists?(memberships(:john_future).id)
  end

  test "can_cancel? and can_cancel_renewed? allow renewed memberships only when renewal is in a future fiscal year" do
    travel_to "2024-05-01"
    assert memberships(:jane).can_cancel?
    assert_not memberships(:jane).can_cancel_renewed?

    assert memberships(:john).can_cancel?
    assert memberships(:john).can_cancel_renewed?

    # Past membership whose renewed_membership is in the current fiscal year (2024)
    assert_not memberships(:john_past).can_cancel?
    assert_not memberships(:john_past).can_cancel_renewed?

    # Current-year renewed membership whose future membership itself was already renewed
    memberships(:john_future).update_column(:renewed_at, Time.current)
    assert_not memberships(:john).reload.can_cancel_renewed?
    assert_not memberships(:john).can_cancel?
    memberships(:john_future).update_column(:renewed_at, nil)

    # Even if a current-FY renewed_membership starts in the future, it is not in a future fiscal year
    travel_to "2025-01-01"
    Current.reset
    memberships(:john_future).update_column(:started_on, Date.new(2025, 2, 1))
    assert memberships(:john_future).reload.future?
    assert_not memberships(:john).reload.can_cancel_renewed?
    assert_not memberships(:john).can_cancel?

    # Past fiscal year renewed_membership
    assert_not memberships(:john_past).reload.can_cancel_renewed?
    assert_not memberships(:john_past).can_cancel?
  end

  test "cancel_renewed! destroys future membership and cancels current membership" do
    travel_to "2024-05-01"
    membership = memberships(:john)
    future_membership = memberships(:john_future)

    assert_difference -> { Membership.count }, -1 do
      membership.cancel_renewed!
    end

    assert_not Membership.exists?(future_membership.id)
    membership.reload
    assert_equal :renewal_canceled, membership.renewal_state
    assert membership.canceled?
    assert_not membership.renew
    assert_nil membership.renewed_at
    assert_nil membership.renewal_opened_at
    assert_nil membership.renewal_annual_fee
    assert membership.member.reload.active?
  end

  test "cancel_renewed! supports renewal_annual_fee for support cancellation" do
    travel_to "2024-05-01"
    membership = memberships(:john)
    future_membership = memberships(:john_future)

    assert_difference -> { Membership.count }, -1 do
      membership.cancel_renewed!(renewal_annual_fee: true)
    end

    assert_not Membership.exists?(future_membership.id)
    membership.reload
    assert_equal :renewal_canceled, membership.renewal_state
    assert_equal Current.org.annual_fee, membership.renewal_annual_fee
  end

  test "cancel_renewed! destroys unsent future invoices and cancels sent future invoices" do
    travel_to "2024-05-01"
    membership = memberships(:john)
    future_membership = memberships(:john_future)
    sent_invoice = create_membership_invoice(
      member: members(:john),
      entity: future_membership,
      date: Date.new(2024, 12, 1),
      membership_amount_fraction: 2,
      sent_at: Time.current)
    unsent_invoice = create_membership_invoice(
      member: members(:john),
      entity: future_membership,
      date: Date.new(2024, 12, 15),
      membership_amount_fraction: 1,
      sent_at: nil)

    assert sent_invoice.open?
    assert_not unsent_invoice.sent?
    assert unsent_invoice.can_destroy?

    assert_difference -> { Membership.count }, -1 do
      membership.cancel_renewed!
    end

    assert_not Membership.exists?(future_membership.id)
    assert_not Invoice.exists?(unsent_invoice.id)
    assert sent_invoice.reload.canceled?
    assert_equal :renewal_canceled, membership.reload.renewal_state
  end

  test "cancel_renewed! rolls back when a future invoice cannot be destroyed or canceled" do
    travel_to "2024-05-01"
    membership = memberships(:john)
    future_membership = memberships(:john_future)
    processing_invoice = create_membership_invoice(
      member: members(:john),
      entity: future_membership,
      date: Date.new(2024, 12, 1))
    processing_invoice.update_column(:state, Invoice::PROCESSING_STATE)

    assert_no_difference -> { Membership.count } do
      assert_raises(InvalidTransitionError) do
        membership.cancel_renewed!
      end
    end

    assert Membership.exists?(future_membership.id)
    assert membership.reload.renewed?
    assert membership.renew
  end

  test "cancel_renewed! raises when renewed membership is in the current or a past fiscal year" do
    travel_to "2024-05-01"
    assert_no_difference -> { Membership.count } do
      assert_raises(RuntimeError) { memberships(:john_past).cancel_renewed! }
    end
    assert memberships(:john_past).reload.renewed?

    travel_to "2025-05-01"
    Current.reset
    assert_no_difference -> { Membership.count } do
      assert_raises(RuntimeError) { memberships(:john).reload.cancel_renewed! }
    end
    assert memberships(:john).reload.renewed?
    assert Membership.exists?(memberships(:john_future).id)
  end

  test "cancel! itself sends no member or admin emails" do
    mail_templates(:membership_renewal).update!(active: true)
    mail_templates(:membership_renewal_reminder).update!(active: true)
    membership = memberships(:jane)
    mark_open_renewal!(membership)

    assert_no_difference -> { MembershipMailer.deliveries.size } do
      assert_no_difference -> { AdminMailer.deliveries.size } do
        membership.cancel!
        perform_enqueued_jobs
      end
    end

    assert membership.reload.canceled?
  end

  private

  def mark_open_renewal!(membership)
    membership.update_columns(
      renew: true,
      renewed_at: nil,
      renewal_opened_at: Time.current)
    membership.reload
  end

  def mark_cross_fiscal_year_open_renewal!(membership)
    membership.update_columns(
      started_on: Date.new(2023, 1, 1),
      ended_on: Date.new(2024, 6, 30),
      renew: true,
      renewed_at: nil,
      renewal_opened_at: Time.current)
    membership.reload
  end
end
