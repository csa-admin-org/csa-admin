# frozen_string_literal: true

require "test_helper"

class BasketsControllerTest < ActionDispatch::IntegrationTest
  setup do
    travel_to "2024-01-01"
    host! "admin.acme.test"
    org(features: [ :absence ], trial_baskets_count: 0, absences_billed: true)
    login admins(:super)

    @membership = memberships(:john)
    @membership.update!(absences_included_annually: 1)
    @basket = @membership.baskets.second
    create_absence(
      member: @membership.member,
      started_on: @basket.delivery.date,
      ended_on: @basket.delivery.date + 1.day)
    @basket.reload
  end

  test "index renders without looking up a basket for breadcrumbs" do
    get baskets_path

    assert_response :success
    assert_select ".admin-breadcrumb-list a[href=?]", members_path, count: 0
  end

  test "edit shows billed extra formula when dynamic pricing is on" do
    org(
      features: [ :absence, :basket_price_extra ],
      basket_price_extra_dynamic_pricing: "{{ extra | times: 2 }}")
    basket = baskets(:jane_1)

    get edit_basket_path(basket)

    assert_response :success
    extra = css_select("#basket_price_extra").first
    assert extra
    assert_equal "0.0", extra["value"].to_s
    assert_select "#basket_calculated_price_extra[disabled]"
    assert_select "turbo-frame#membership-basket-price-extra"
  end

  test "edit has no extra formula when dynamic pricing is off" do
    org(features: [ :absence, :basket_price_extra ])
    basket = baskets(:jane_1)

    get edit_basket_path(basket)

    assert_response :success
    assert_select "#basket_price_extra"
    assert_select "#basket_calculated_price_extra", false
    assert_select "turbo-frame#membership-basket-price-extra", false
  end

  test "basket price extra preview uses that basket's size and complements" do
    org(
      features: [ :absence, :basket_price_extra ],
      basket_price_extra_dynamic_pricing: <<-LIQUID)
      {% assign price = basket_size_price | plus: complements_price %}
      {{ price | times: extra }}
    LIQUID
    basket = baskets(:jane_1)

    get basket_price_extra_preview_baskets_path, params: {
      year: 2024,
      basket: {
        price_extra: 2,
        basket_size_id: basket.basket_size_id,
        basket_size_price: "",
        baskets_basket_complements_attributes: {
          "0" => { basket_complement_id: basket_complements(:bread).id, quantity: 1, price: "" }
        }
      }
    }

    assert_response :success
    assert_select "turbo-frame#membership-basket-price-extra [data-billed-extra='#{ApplicationController.helpers.cur((30 + 4) * 2)}']"
  end

  test "edit blanks catalog prices that match the default" do
    basket = memberships(:jane).baskets.first

    get edit_basket_path(basket)

    assert_response :success
    size_price = css_select("#basket_basket_size_price").first
    assert_equal "", size_price["value"].to_s
    assert_equal "30", size_price["placeholder"]
    depot_price = css_select("#basket_depot_price").first
    assert_equal "", depot_price["value"].to_s
    assert_equal "4", depot_price["placeholder"]
    assert_select "#basket_basket_size_id option[value='#{basket.basket_size_id}'][data-price='30']"
    assert_select "#basket_depot_id option[value='#{basket.depot_id}'][data-price='4']"
  end

  test "edit form only shows shift controls for included absent basket" do
    get edit_basket_path(@basket)

    assert_response :success
    assert_select "select#basket_shift_target_basket_id"
    assert_select "select#basket_delivery_id", count: 0
    assert_select "select#basket_depot_id", count: 0
    assert_select "select#basket_basket_size_id", count: 0
    assert_select "input#basket_quantity", count: 0
  end

  test "edit form keeps the declined shift selected" do
    @basket.update!(shift_declined_at: Time.current)

    get edit_basket_path(@basket)

    assert_response :success
    assert_select "select#basket_shift_target_basket_id > option[value=declined][selected]"
  end

  test "one-step shift creates the absence and moves a billed present basket" do
    source = @membership.baskets.normal.billable.first
    target = @membership.baskets.normal.where.not(id: source.id).last
    source_quantity = source.quantity
    target_quantity = target.quantity

    assert_difference -> { Absence.count } => 1, -> { BasketShift.count } => 1 do
      patch basket_path(source), params: {
        basket: { shift_target_basket_id: target.id }
      }
    end

    assert_redirected_to membership_path(@membership)
    source.reload
    target.reload
    absence = source.absence

    assert_equal source.delivery.date, absence.started_on
    assert_equal source.delivery.date, absence.ended_on
    assert_equal target, source.shift_as_source.target_basket
    assert_equal 0, source.quantity
    assert_equal target_quantity + source_quantity, target.quantity
    assert_not target.absent?
  end

  test "one-step shift does not mark the target provisionally absent" do
    @membership.update!(absences_included_annually: 3)
    baskets = @membership.baskets.normal.billable.to_a
    source = baskets.first
    target = baskets.last

    assert_not_equal source, target

    patch basket_path(source), params: {
      basket: { shift_target_basket_id: target.id }
    }

    assert_redirected_to membership_path(@membership)
    assert_equal target, source.reload.shift_as_source.target_basket
    assert_not target.reload.absent?
  end

  test "edit does not offer a shift for a basket that already received one" do
    source = @membership.baskets.normal.billable.first
    target = @membership.baskets.normal.where.not(id: source.id).last

    patch basket_path(source), params: {
      basket: { shift_target_basket_id: target.id }
    }
    assert_redirected_to membership_path(@membership)

    get edit_basket_path(target)

    assert_response :success
    assert_select "select#basket_shift_target_basket_id", count: 0
  end

  test "edit form hides the shift when the basket cannot be shifted" do
    basket = @membership.baskets.normal.billable.first
    basket.update_columns(quantity: 0)

    get edit_basket_path(basket)

    assert_response :success
    assert_select "select#basket_shift_target_basket_id", count: 0
  end

  test "update removes a complement posted with a blank price" do
    org(
      features: [ :absence, :basket_price_extra ],
      basket_price_extra_dynamic_pricing: "{{ complements_price | times: extra }}")
    basket = baskets(:jane_1)
    complement = basket.baskets_basket_complements.sole

    patch basket_path(basket), params: {
      basket: {
        price_extra: "6.0",
        basket_size_id: basket.basket_size_id,
        basket_size_price: basket.basket_size_price,
        quantity: basket.quantity,
        depot_id: basket.depot_id,
        baskets_basket_complements_attributes: {
          "0" => {
            id: complement.id,
            basket_complement_id: complement.basket_complement_id,
            price: "",
            quantity: "1",
            _destroy: "1"
          }
        }
      }
    }

    assert_redirected_to membership_path(basket.membership)
    basket.reload
    assert_empty basket.baskets_basket_complements
    assert_equal 0, basket.complements_price
    assert_equal 0, basket.calculated_price_extra
  end

  test "update only permits shift for included absent basket" do
    target = @membership.baskets.last
    source_quantity = @basket.quantity
    target_quantity = target.quantity
    basket_size = @basket.basket_size
    depot = @basket.depot

    patch basket_path(@basket), params: {
      basket: {
        shift_target_basket_id: target.id,
        basket_size_id: basket_sizes(:small).id,
        depot_id: depots(:bakery).id,
        quantity: 7
      }
    }

    assert_redirected_to membership_path(@membership)
    assert_equal target, @basket.reload.shift_as_source.target_basket
    assert_equal basket_size, @basket.basket_size
    assert_equal depot, @basket.depot
    assert_equal 0, @basket.quantity
    assert_equal target_quantity + source_quantity, target.reload.quantity
  end
end
