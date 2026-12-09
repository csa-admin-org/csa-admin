# frozen_string_literal: true

require "test_helper"

class Member::DiscardableTest < ActiveSupport::TestCase
  test "display_id returns id for kept member" do
    member = members(:john)
    assert_not member.discarded?
    assert_equal member.id, member.display_id
  end

  test "display_id returns id for discarded but not anonymized member" do
    member = members(:mary)
    member.update_columns(state: "inactive", discarded_at: Time.current)
    assert_equal member.id, member.display_id
  end

  test "display_id returns nil for anonymized member" do
    member = members(:mary)
    member.update_columns(state: "inactive", discarded_at: Time.current, anonymized_at: Time.current)
    assert_nil member.display_id
  end

  test "exports do not leak raw member_id" do
    # Patterns that indicate raw member_id usage in exports (without safe display_id wrapper)
    dangerous_patterns = [
      # column(:member_id) or column :member_id without a block
      /column\s*[\(:]?\s*:?member_id\s*\)?(?:\s*,|\s*$)/,
      # &:member_id shorthand
      /&:member_id/,
      # Direct .member_id or .member.id in map blocks for exports
      /\.map\s*\{[^}]*\.member_id\s*\}/,
      /\.map\s*\{[^}]*\.member\.id\s*\}/,
      /\.map\s*\(&:member_id\)/
    ]

    # Files that contain export code (CSV blocks, XLSX builders)
    export_files = Dir.glob(Rails.root.join("app/admin/**/*.rb")) +
                   Dir.glob(Rails.root.join("app/models/xlsx/**/*.rb")) +
                   Dir.glob(Rails.root.join("app/models/**/*csv*.rb"))

    violations = []

    export_files.each do |file|
      content = File.read(file)
      relative_path = Pathname.new(file).relative_path_from(Rails.root)

      # Only check within csv do blocks for admin files
      if file.include?("/admin/")
        # Extract csv do ... end blocks
        csv_blocks = content.scan(/csv do.*?^  end/m)
        check_content = csv_blocks.join("\n")
      else
        check_content = content
      end

      dangerous_patterns.each do |pattern|
        if check_content.match?(pattern)
          violations << "#{relative_path}: matches #{pattern.inspect}"
        end
      end
    end

    assert_empty violations,
      "Found raw member_id usage in exports (use member&.display_id instead):\n  #{violations.join("\n  ")}"
  end

  # discardability_reasons tests

  test "discardability_reasons returns empty array for eligible member" do
    member = members(:mary) # inactive member
    assert member.inactive?
    assert_empty member.discardability_reasons
  end

  test "discardability_reasons includes :not_inactive for active member" do
    member = members(:john) # active member
    assert member.active?
    assert_includes member.discardability_reasons, :not_inactive
  end

  test "discardability_reasons includes :not_inactive for waiting member" do
    member = members(:aria) # waiting member
    assert member.waiting?
    assert_includes member.discardability_reasons, :not_inactive
  end

  test "discardability_reasons includes :not_inactive for support member" do
    member = members(:martha) # support member
    assert member.support?
    assert_includes member.discardability_reasons, :not_inactive
  end

  test "discardability_reasons includes :open_invoices when processing invoices exist" do
    member = members(:mary)
    Invoice.create!(member: member, date: Date.current, entity_type: "AnnualFee", annual_fee: 30)
    perform_enqueued_jobs
    invoice = member.invoices.last
    invoice.update_column(:state, "processing")

    assert_includes member.discardability_reasons, :open_invoices
  end

  test "discardability_reasons includes :open_invoices when open invoices exist" do
    member = members(:mary)
    Invoice.create!(member: member, date: Date.current, entity_type: "AnnualFee", annual_fee: 30)
    perform_enqueued_jobs

    assert_includes member.discardability_reasons, :open_invoices
  end

  test "discardability_reasons excludes :open_invoices when only closed invoices exist" do
    member = members(:mary)
    Invoice.create!(member: member, date: Date.current, entity_type: "AnnualFee", annual_fee: 30)
    perform_enqueued_jobs
    member.invoices.last.update_column(:state, "closed")

    assert_not_includes member.discardability_reasons, :open_invoices
  end

  test "discardability_reasons includes :billable_memberships when billable membership exists" do
    travel_to "2024-01-01"
    member = members(:jane)
    member.update_column(:state, "inactive")
    # Jane has a current membership from fixtures that is billable

    assert_includes member.discardability_reasons, :billable_memberships
  end

  test "discardability_reasons includes :pending_shop_orders when pending orders exist" do
    travel_to "2024-04-01"
    org(features: %w[shop])
    member = members(:mary)
    member.update!(shop_depot_id: depots(:farm).id)

    delivery = deliveries(:thursday_1)
    delivery.update!(shop_open: true)

    order = Shop::Order.create!(member: member, delivery: delivery)
    order.update_column(:state, "pending")

    assert_includes member.discardability_reasons, :pending_shop_orders
  end

  test "discardability_reasons can return multiple reasons" do
    travel_to "2024-01-01"
    member = members(:jane) # active member with memberships
    Invoice.create!(member: member, date: Date.current, entity_type: "AnnualFee", annual_fee: 30)
    perform_enqueued_jobs

    reasons = member.discardability_reasons

    assert_includes reasons, :not_inactive
    assert_includes reasons, :open_invoices
    assert_includes reasons, :billable_memberships
  end

  test "can_discard? returns true when discardability_reasons is empty" do
    member = members(:mary)
    assert_empty member.discardability_reasons
    assert member.can_discard?
  end

  test "can_discard? returns false when discardability_reasons is not empty" do
    member = members(:john)
    assert_not_empty member.discardability_reasons
    assert_not member.can_discard?
  end

  # can_delete? tests

  test "can_delete? returns true for pending member" do
    member = create_member(state: "pending")
    assert member.pending?
    assert member.can_delete?
  end

  test "can_delete? returns true for brand-new pending shop-only signup" do
    member = create_member(
      state: "pending",
      shop_depot: depots(:farm),
      waiting_basket_size: nil,
      waiting_depot: nil)
    assert member.pending?
    assert member.can_delete?

    assert_difference "Member.count", -1 do
      member.destroy
    end
  end

  test "can_delete? returns false for pending shop-depot re-registration" do
    member = members(:mary)
    member.update!(shop_depot: depots(:farm))
    assert MemberRegistration.new(member, {
      waiting_basket_size_id: basket_sizes(:small).id,
      waiting_depot_id: depots(:farm).id
    }).save
    member.reload

    assert member.pending?
    assert_not member.can_delete?
    assert_not member.can_destroy?
    assert_raises(RuntimeError) { member.destroy }
  end

  test "can_delete? returns true for inactive member without related billing records" do
    member = members(:mary)
    assert member.inactive?
    assert member.can_delete?
  end

  test "can_delete? returns false for inactive member with payments" do
    member = members(:mary)
    member.payments.create!(amount: 10, date: Date.current)

    assert member.can_discard?
    assert_not member.can_delete?
  end

  test "can_delete? returns false for inactive member with closed invoices" do
    member = members(:mary)
    Invoice.create!(member: member, date: Date.current, entity_type: "AnnualFee", annual_fee: 30)
    perform_enqueued_jobs
    member.invoices.last.update_column(:state, "closed")

    assert member.can_discard?
    assert_not member.can_delete?
  end

  test "can_delete? returns false for active member" do
    member = members(:john)
    assert_not member.can_delete?
  end

  # can_destroy? and destroy routing tests

  test "can_destroy? returns false for discarded member" do
    member = members(:mary)
    member.payments.create!(amount: 10, date: Date.current)
    member.discard

    assert_not member.can_destroy?
  end

  test "destroy hard-deletes member when can_delete? is true" do
    member = create_member(state: "pending")

    assert_difference "Member.count", -1 do
      member.destroy
    end
    assert_raises(ActiveRecord::RecordNotFound) { member.reload }
  end

  test "destroy soft-discards member when only can_discard? is true" do
    member = discardable_member
    member.payments.create!(amount: 10, date: Date.current)

    assert_no_difference "Member.count" do
      assert_difference "Member.kept.count", -1 do
        member.destroy
      end
    end
    assert member.reload.discarded?
    assert_empty member.active_emails
  end

  test "destroy raises error when neither can_delete? nor can_discard? is true" do
    member = members(:john)

    error = assert_raises(RuntimeError) { member.destroy }
    assert_equal "Cannot destroy Member##{member.id}", error.message
  end

  # void_unapplied_promotion tests

  test "discard voids unapplied promotion claims and keeps applied claims intact" do
    travel_to "2024-01-01"
    member = discardable_member
    past_membership = create_membership(
      member: member,
      started_on: "2023-01-01",
      ended_on: "2023-12-31")
    member.update_columns(state: "inactive")

    promo_applied = Promotion.create!(name: "Applied", amount: 15)
    promo_unapplied = Promotion.create!(name: "Unapplied", amount: 20)
    applied_claim = PromotionClaim.create!(
      promotion: promo_applied,
      member: member,
      membership: past_membership,
      name: promo_applied.name,
      amount: 15)
    unapplied_claim = PromotionClaim.create!(
      promotion: promo_unapplied,
      member: member,
      name: promo_unapplied.name,
      amount: 20)

    assert member.can_discard?
    assert_not member.can_delete?

    member.destroy

    assert member.reload.discarded?
    assert unapplied_claim.reload.voided?
    assert_not applied_claim.reload.voided?
  end
end
