# frozen_string_literal: true

require "test_helper"

class MembershipsRenewalTest < ActiveSupport::TestCase
  setup { travel_to "2024-01-01" }

  test "open_all! skips memberships when no form-offered depot has deliveries in the renewal year" do
    mail_templates(:membership_renewal).update!(active: true)
    empty = assign_depot_without_renewal_year_deliveries!(memberships(:jane))
    hide_other_depots!(empty.depot)
    working = memberships(:bob)

    MembershipsRenewal.new(2024).open_all!
    perform_enqueued_jobs

    assert_nil empty.reload.renewal_opened_at
    assert working.reload.renewal_opened_at
  end

  test "open_all! opens a membership whose current depot is empty when another visible depot has deliveries" do
    mail_templates(:membership_renewal).update!(active: true)
    empty = assign_depot_without_renewal_year_deliveries!(memberships(:jane))
    working = memberships(:bob)

    MembershipsRenewal.new(2024).open_all!
    perform_enqueued_jobs

    assert empty.reload.renewal_opened_at
    assert working.reload.renewal_opened_at
  end

  test "renew_all! raises when a membership depot has no deliveries in the renewal year" do
    membership = assign_depot_without_renewal_year_deliveries!(memberships(:jane))

    error = nil
    assert_no_enqueued_jobs only: MembershipRenewalJob do
      error = assert_raises(MembershipRenewal::MissingDeliveriesError) do
        MembershipsRenewal.new(2024).renew_all!
      end
    end

    assert_equal missing_depot_deliveries_message(membership), error.message
  end

  test "actionable? depends on future deliveries, renewable count, and fiscal year" do
    renewal = MembershipsRenewal.new(2024)
    assert renewal.future_deliveries?
    assert renewal.actionable?

    assert_not MembershipsRenewal.new(2025).future_deliveries?
    assert_not MembershipsRenewal.new(2025).actionable?

    travel_to("2025-01-01") do
      Current.reset
      assert MembershipsRenewal.new(2024).actionable?
      assert_not MembershipsRenewal.new(2023).actionable?
    end
    Current.reset

    Membership.during_year(2024).not_renewed.update_all(renew: false)
    assert_not MembershipsRenewal.new(2024).actionable?
  end

  test "scopes and counts reflect renewal states" do
    jane = memberships(:jane)
    bob = memberships(:bob)
    anna = memberships(:anna)
    john = memberships(:john)

    jane.update_column(:renewal_opened_at, Time.current)
    anna.update_columns(renew: false)

    renewal = MembershipsRenewal.new(2024)

    assert_equal [ john, jane, bob ].map(&:id).sort, renewal.to_renew.pluck(:id).sort
    assert_equal [ john ], renewal.renewed.to_a
    assert_equal 1, renewal.renewed_count
    assert_equal [ jane, bob ].map(&:id).sort, renewal.renewable.pluck(:id).sort
    assert_equal 2, renewal.renewable_count
    assert_equal [ jane ], renewal.opened.to_a
    assert_equal 1, renewal.opened_count
    assert_equal [ bob ], renewal.openable.to_a
    assert_equal 1, renewal.openable_count
    assert_equal [], renewal.canceled.to_a
    assert_equal 0, renewal.canceled_count

    jane_canceled = create_membership(
      member: create_member,
      started_on: "2024-01-01",
      ended_on: "2024-12-31")
    jane_canceled.cancel!
    renewal_after_cancel = MembershipsRenewal.new(2024)
    assert_equal [ jane_canceled ], renewal_after_cancel.canceled.to_a
    assert_equal 1, renewal_after_cancel.canceled_count
  end

  test "custom_activity_participations_reset_count counts non-default renewable memberships when reset" do
    org(features: %w[activity], membership_renewed_attributes: %w[baskets_price_extra])
    # All 3 renewable fixture memberships (jane, bob, anna) differ from their basket size default
    assert_equal 3, MembershipsRenewal.new(2024).custom_activity_participations_reset_count

    memberships(:bob).update_columns(activity_participations_demanded_annually: 2)
    memberships(:anna).update_columns(activity_participations_demanded_annually: 3)
    assert_equal 1, MembershipsRenewal.new(2024).custom_activity_participations_reset_count

    org(features: %w[activity], membership_renewed_attributes: %w[activity_participations])
    assert_equal 0, MembershipsRenewal.new(2024).custom_activity_participations_reset_count

    org(features: [], membership_renewed_attributes: [])
    assert_equal 0, MembershipsRenewal.new(2024).custom_activity_participations_reset_count
  end

  test "renewing? and opening? detect activity within the last 5 seconds" do
    renewal = MembershipsRenewal.new(2024)
    memberships(:john).update_column(:created_at, 10.seconds.ago)
    assert_not renewal.renewing?
    assert_not renewal.opening?

    memberships(:john).update_column(:created_at, 2.seconds.ago)
    memberships(:jane).update_column(:renewal_opened_at, 2.seconds.ago)
    assert renewal.renewing?
    assert renewal.opening?

    memberships(:jane).update_column(:renewal_opened_at, 10.seconds.ago)
    assert_not renewal.opening?
  end

  test "renew_all! raises when no deliveries exist in next fiscal year" do
    assert_raises(MembershipRenewal::MissingDeliveriesError) do
      MembershipsRenewal.new(2025).renew_all!
    end
  end

  test "renew_all! enqueues and processes renewal jobs for all renewable memberships" do
    renewal = MembershipsRenewal.new(2024)
    renewable_ids = renewal.renewable.pluck(:id)
    assert_equal 3, renewable_ids.size

    assert_enqueued_jobs 3, only: MembershipRenewalJob do
      renewal.renew_all!
    end

    perform_enqueued_jobs

    assert_equal 0, MembershipsRenewal.new(2024).renewable_count
    assert_equal 4, MembershipsRenewal.new(2024).renewed_count
  end

  test "renew_all! renews a member with two memberships in the same fiscal year" do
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

    MembershipsRenewal.new(2024).renew_all!
    perform_enqueued_jobs

    assert later.reload.renewed?
    assert_equal Date.new(2025, 1, 1), later.renewed_membership.started_on
    assert_not earlier.reload.renewed?
  end

  test "open_all! raises when no deliveries exist in next fiscal year" do
    assert_raises(MembershipRenewal::MissingDeliveriesError) do
      MembershipsRenewal.new(2025).open_all!
    end
  end

  test "open_all! enqueues open renewal jobs only for openable memberships" do
    mail_templates(:membership_renewal).update!(active: true)
    opened_at = 1.day.ago
    memberships(:jane).update_column(:renewal_opened_at, opened_at)

    renewal = MembershipsRenewal.new(2024)

    assert_enqueued_jobs 2, only: MembershipOpenRenewalJob do
      renewal.open_all!
    end

    enqueued_gids = enqueued_jobs
      .select { |job| job["job_class"] == "MembershipOpenRenewalJob" }
      .map { |job| job["arguments"].first["_aj_globalid"] }
    assert_equal [ memberships(:bob).to_global_id.to_s, memberships(:anna).to_global_id.to_s ].sort,
      enqueued_gids.sort

    perform_enqueued_jobs

    assert_equal opened_at.to_i, memberships(:jane).reload.renewal_opened_at.to_i
    assert memberships(:bob).reload.renewal_opened_at
    assert memberships(:anna).reload.renewal_opened_at
  end

  test "scopes counts, open_all!, and renew_all! to the provided memberships relation" do
    mail_templates(:membership_renewal).update!(active: true)
    bakery = depots(:bakery)
    scoped = Membership.where(depot: bakery)
    renewal = MembershipsRenewal.new(2024, scoped)

    assert_equal [ memberships(:jane).id, memberships(:anna).id ].sort, renewal.openable.pluck(:id).sort
    assert_equal 2, renewal.openable_count
    assert_equal 2, renewal.renewable_count
    assert_equal 0, renewal.renewed_count

    assert_enqueued_jobs 2, only: MembershipOpenRenewalJob do
      renewal.open_all!
    end
    perform_enqueued_jobs

    assert memberships(:jane).reload.renewal_opened_at
    assert memberships(:anna).reload.renewal_opened_at
    assert_nil memberships(:bob).reload.renewal_opened_at

    assert_enqueued_jobs 2, only: MembershipRenewalJob do
      MembershipsRenewal.new(2024, scoped).renew_all!
    end
    perform_enqueued_jobs

    assert memberships(:jane).reload.renewed?
    assert memberships(:anna).reload.renewed?
    assert_not memberships(:bob).reload.renewed?
  end
end
