# frozen_string_literal: true

require "test_helper"

class Members::ForcedDeliveriesControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "members.acme.test"
    org(features: [ :absence ], absence_notice_period_in_days: 7)
  end

  test "create forces a provisionally absent basket" do
    membership = memberships(:jane)
    membership.update_column(:absences_included_reminder_sent_at, Time.current)
    basket = baskets(:jane_10)
    basket.update_columns(state: "absent", absence_id: nil, billable: false)

    login(members(:jane))
    travel_to basket.delivery.date - 14.days

    assert_difference "ForcedDelivery.count", 1 do
      post members_basket_forced_delivery_path(basket)
    end

    assert_redirected_to members_deliveries_path
    assert_equal I18n.t("members.forced_deliveries.create.flash.notice"), flash[:notice]

    forced_delivery = ForcedDelivery.last
    assert_equal membership, forced_delivery.membership
    assert_equal basket.delivery, forced_delivery.delivery
  end

  test "create redirects with alert when basket cannot be forced" do
    membership = memberships(:jane)
    membership.update_column(:absences_included_reminder_sent_at, nil) # Reminder not sent
    basket = baskets(:jane_10)
    basket.update_columns(state: "absent", absence_id: nil, billable: false)

    login(members(:jane))
    travel_to basket.delivery.date - 14.days

    assert_no_difference "ForcedDelivery.count" do
      post members_basket_forced_delivery_path(basket)
    end

    assert_redirected_to members_deliveries_path
    assert_equal I18n.t("members.forced_deliveries.create.flash.alert"), flash[:alert]
  end

  test "create requires authentication" do
    basket = baskets(:jane_10)

    post members_basket_forced_delivery_path(basket)

    assert_redirected_to members_login_path
  end

  test "create cannot force another member's basket" do
    basket = baskets(:jane_10)

    login(members(:john)) # Different member
    travel_to basket.delivery.date - 14.days

    assert_no_difference "ForcedDelivery.count" do
      post members_basket_forced_delivery_path(basket)
    end

    # Should get 404 since John can't access Jane's basket
    assert_response :not_found
  end

  test "deliveries shows force button only for reminded provisionally absent basket" do
    travel_to "2024-04-01"
    membership = memberships(:jane)
    basket = baskets(:jane_10)
    basket.update_columns(state: "absent", absence_id: nil, billable: false)
    login(members(:jane))

    travel_to basket.delivery.date - 14.days

    membership.update_columns(absences_included: 1, absences_included_reminder_sent_at: nil)
    get members_deliveries_path(all_future_deliveries: true)
    assert_response :success
    assert_select "#basket_#{basket.id} form[action='#{members_basket_forced_delivery_path(basket)}']", count: 0

    membership.update_columns(absences_included: 1, absences_included_reminder_sent_at: Time.current)
    get members_deliveries_path(all_future_deliveries: true)
    assert_response :success
    assert_select "#basket_#{basket.id} form[action='#{members_basket_forced_delivery_path(basket)}']"

    basket.update_columns(absence_id: absences(:jane_thursday_5).id)
    get members_deliveries_path(all_future_deliveries: true)
    assert_response :success
    assert_select "#basket_#{basket.id} form[action='#{members_basket_forced_delivery_path(basket)}']", count: 0
  end

  test "deliveries gates absences included notice by mode, remaining absences, and forced baskets" do
    travel_to "2024-04-01"
    membership = memberships(:jane)
    basket = baskets(:jane_10)
    login(members(:jane))

    org(features: [ :absence ], absences_included_mode: "provisional_absence")
    membership.update_column(:absences_included, 3)
    get members_deliveries_path
    assert_response :success
    assert_select "a[href='#{members_absences_path}']", /1 of 3.*2.*still unused!/m

    org(features: [ :absence ], absences_included_mode: "provisional_delivery")
    membership.update_column(:absences_included, 2)
    get members_deliveries_path
    assert_response :success
    assert_select "a[href='#{members_absences_path}']", /delivered at year end/

    membership.update_column(:absences_included, 1)
    get members_deliveries_path
    assert_response :success
    assert_select "a[href='#{members_absences_path}']", text: /unused/, count: 0

    org(features: [ :absence ], absences_included_mode: "provisional_absence")
    membership.update_columns(absences_included: 2, absences_included_reminder_sent_at: Time.current)
    basket.update_columns(state: "absent", absence_id: nil, billable: false)
    travel_to basket.delivery.date - 14.days
    ForcedDelivery.create!(membership: membership, delivery: basket.delivery)
    get members_deliveries_path
    assert_response :success
    assert_select "a[href='#{members_absences_path}']", text: /Request delivery/, count: 0
  end
end
