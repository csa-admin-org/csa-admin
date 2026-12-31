# frozen_string_literal: true

require "test_helper"

class AdminCustomActionsAuthorizationTest < ActionDispatch::IntegrationTest
  setup do
    travel_to "2024-07-02"
    host! "admin.acme.test"
    org(features: %i[absence activity basket_content bidding_round shop])
  end

  test "read-only admin is denied on all mutating ActiveAdmin custom actions" do
    invoice = invoices(:annual_fee)
    membership = memberships(:john)
    member = members(:john)
    payment = payments(:other_closed)
    order = create_shop_order(member: members(:jane), delivery: deliveries(:monday_1))
    participation = activity_participations(:john_harvest)
    promotion = Promotion.create!(name: "Summer", amount: 20)
    basket = baskets(:john_1)
    product = basket_content_products(:carrots)
    basket_content = create_basket_content(
      product: product,
      delivery: deliveries(:monday_1),
      basket_size_ids_quantities: { basket_sizes(:medium).id => 500 },
      unit: "kg",
      unit_price: 2)
    newsletter = newsletters(:simple)
    mail_delivery = mail_deliveries(:sent_john)
    bidding_round = bidding_rounds(:draft_2024)

    login admins(:external)

    requests = [
      # Invoice
      [ :post, send_overdue_notices_invoices_path ],
      [ :post, send_email_invoice_path(invoice) ],
      [ :post, mark_as_sent_invoice_path(invoice) ],
      [ :post, cancel_invoice_path(invoice) ],
      [ :post, cancel_shop_order_group_invoice_path(invoice) ],
      [ :post, upload_sepa_direct_debit_order_invoice_path(invoice) ],
      # Membership
      [ :post, future_billing_all_memberships_path ],
      [ :post, renew_all_memberships_path ],
      [ :post, open_renewal_all_memberships_path ],
      [ :post, clear_all_activity_participations_demanded_memberships_path, { year: 2023 } ],
      [ :post, open_renewal_membership_path(membership) ],
      [ :post, clear_activity_participations_demanded_membership_path(membership) ],
      [ :post, future_billing_membership_path(membership) ],
      [ :post, stop_membership_path(membership) ],
      [ :post, mark_renewal_as_pending_membership_path(membership) ],
      [ :post, renew_membership_path(membership) ],
      [ :post, cancel_membership_path(membership) ],
      [ :post, cancel_keep_support_membership_path(membership) ],
      # Member
      [ :post, validate_member_path(member) ],
      [ :post, reject_member_path(member) ],
      [ :post, deactivate_member_path(member) ],
      [ :post, create_membership_member_path(member) ],
      [ :post, disable_sepa_member_path(member) ],
      [ :post, resend_welcome_email_member_path(member) ],
      [ :post, recurring_billing_member_path(member) ],
      [ :post, force_share_billing_member_path(member) ],
      # Payment
      [ :post, import_payments_path ],
      [ :post, ignore_payment_path(payment) ],
      [ :post, unignore_payment_path(payment) ],
      # Shop::Order
      [ :post, cancel_shop_order_path(order) ],
      [ :post, invoice_shop_order_path(order) ],
      [ :post, invoice_period_shop_order_path(order) ],
      # ActivityParticipation
      [ :post, invoice_all_activity_participations_path, { year: 2023 } ],
      [ :post, validate_activity_participation_path(participation) ],
      [ :post, reject_activity_participation_path(participation) ],
      # Promotion
      [ :post, archive_promotion_path(promotion) ],
      [ :post, unarchive_promotion_path(promotion) ],
      # Basket
      [ :post, force_basket_path(basket) ],
      [ :delete, unforce_basket_path(basket) ],
      # BasketContent & BasketContent::Product
      [ :post, duplicate_all_basket_contents_path, { from: deliveries(:monday_1).id, to: deliveries(:monday_2).id } ],
      [ :patch, inline_update_basket_content_path(basket_content), { basket_content: { unit_price: 9 } } ],
      [ :patch, toggle_default_price_lock_basket_content_product_path(product) ],
      [ :patch, inline_update_default_price_basket_content_product_path(product), { basket_content_product: { default_unit_price: 9 } } ],
      # Newsletter & MailDelivery
      [ :put, unschedule_newsletter_path(newsletter) ],
      [ :post, send_email_newsletter_path(newsletter) ],
      [ :post, withdraw_publication_newsletter_path(newsletter) ],
      [ :post, deliver_missing_member_newsletter_path(newsletter) ],
      [ :post, deliver_missing_email_mail_delivery_path(mail_delivery), { email: "john@doe.com" } ],
      # BiddingRound
      [ :post, open_bidding_round_path(bidding_round) ],
      [ :post, complete_bidding_round_path(bidding_round) ],
      [ :post, fail_bidding_round_path(bidding_round) ],
      [ :get, export_csv_bidding_round_path(bidding_round) ]
    ]

    requests.each do |method, path, params|
      public_send(method, path, params: params)

      assert_redirected_to root_path, "Expected #{method.upcase} #{path} to deny read-only admin"
      assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert],
        "Expected access denied alert for #{method.upcase} #{path}"
    end
  end

  test "activity writer can validate and reject participations, denied when activity feature is disabled" do
    admins(:external).permission.update!(rights: { activity: :write })
    login admins(:external)

    validate_target = activity_participations(:john_harvest)
    post validate_activity_participation_path(validate_target)
    assert_redirected_to activity_participation_path(validate_target)
    assert validate_target.reload.validated?

    reject_target = activity_participations(:jane_harvest)
    post reject_activity_participation_path(reject_target)
    assert_redirected_to activity_participation_path(reject_target)
    assert reject_target.reload.rejected?

    org(features: [])
    pending_target = ActivityParticipation.create!(
      member: members(:martha),
      activity: activities(:harvest),
      participants_count: 1)
    post validate_activity_participation_path(pending_target)
    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]
    assert pending_target.reload.pending?
  end

  test "cancel_shop_order_group works for shop writer on group invoice and rejects non-group or billing-only admins" do
    members(:jane).update!(shop_invoice_period: "month")
    order = create_shop_order(member: members(:jane), delivery: deliveries(:monday_1))
    group = Shop::OrderGroup.invoice_orders!([ order ])
    group_invoice = group.reload.invoice
    membership_invoice = create_annual_fee_invoice(member: members(:john))
    membership_invoice.update_columns(entity_type: "Membership", entity_id: memberships(:john).id)

    # Billing writer without shop write is denied
    admins(:external).permission.update!(rights: { billing: :write })
    login admins(:external)
    post cancel_shop_order_group_invoice_path(group_invoice)
    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]
    assert order.reload.invoiced?

    # Shop + membership writer is denied on a non-group (Membership) invoice
    admins(:external).permission.update!(rights: { shop: :write, membership: :write })
    post cancel_shop_order_group_invoice_path(membership_invoice)
    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]
    assert memberships(:john).reload.renew?

    # Shop writer can cancel a real Shop::OrderGroup invoice
    post cancel_shop_order_group_invoice_path(group_invoice)
    assert_redirected_to shop_orders_path(q: { member_id_eq: members(:jane).id }, scope: :pending)
    assert order.reload.pending?
  end

  test "billing writer cannot directly cancel a shop order invoice" do
    order = create_shop_order(member: members(:jane), delivery: deliveries(:monday_1))
    invoice = order.invoice!
    admins(:external).permission.update!(rights: { billing: :write })
    login admins(:external)

    post cancel_invoice_path(invoice)

    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]
    assert_not invoice.reload.canceled?
  end

  test "clear_all_activity_participations_demanded denies current fiscal year even for membership writer" do
    admins(:external).permission.update!(rights: { membership: :write })
    membership = memberships(:john)
    membership.update_columns(activity_participations_demanded: 3, activity_participations_accepted: 0)
    login admins(:external)

    post clear_all_activity_participations_demanded_memberships_path, params: { year: 2024 }

    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]
    assert_equal 3, membership.reload.activity_participations_demanded
  end

  test "deliver_missing_email denies expired and session deliveries even for newsletter writer" do
    admins(:external).permission.update!(rights: { newsletter: :write })
    login admins(:external)

    expired_delivery = mail_deliveries(:sent_john)
    expired_delivery.update_column(:created_at, 2.weeks.ago)
    post deliver_missing_email_mail_delivery_path(expired_delivery), params: { email: "john@doe.com" }
    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]

    session_delivery = MailDelivery.create!(
      mailable_type: "Session",
      mailable_ids: [ 1 ],
      action: "created",
      member: members(:john),
      state: :delivered)
    post deliver_missing_email_mail_delivery_path(session_delivery), params: { email: "john@doe.com" }
    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]
  end

  test "deliver_missing_member denies draft and expired newsletters before looking up member" do
    admins(:external).permission.update!(rights: { newsletter: :write })
    login admins(:external)

    draft = newsletters(:simple)
    post deliver_missing_member_newsletter_path(draft)
    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]

    expired = newsletters(:sent)
    expired.update_column(:sent_at, 2.weeks.ago)
    post deliver_missing_member_newsletter_path(expired), params: { member_id: 0 }
    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]
  end

  test "bidding round custom actions are denied even for superadmin when feature is disabled" do
    org(features: [])
    bidding_round = bidding_rounds(:draft_2024)
    login admins(:super)

    [
      [ :post, open_bidding_round_path(bidding_round) ],
      [ :post, complete_bidding_round_path(bidding_round) ],
      [ :post, fail_bidding_round_path(bidding_round) ],
      [ :get, export_csv_bidding_round_path(bidding_round) ]
    ].each do |method, path|
      public_send(method, path)

      assert_redirected_to root_path
      assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]
    end
  end
end
