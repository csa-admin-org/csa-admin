# frozen_string_literal: true

require "test_helper"

class BasketSizesControllerTest < ActionDispatch::IntegrationTest
  setup do
    travel_to "2024-05-01"
    host! "admin.acme.test"
  end

  test "edit warns when current or future memberships keep their price" do
    login admins(:super)

    get edit_basket_size_path(basket_sizes(:medium))

    assert_response :success
    assert_select ".admin-info-pane", text: /keep their existing price/

    get edit_basket_size_path(basket_sizes(:small))

    assert_response :success
    assert_select ".admin-info-pane", false
  end

  test "form details preview follows the form price" do
    login admins(:super)

    get form_details_preview_basket_sizes_path, params: {
      basket_size: {
        price: 99,
        activity_participations_demanded_annually: 0
      }
    }

    assert_response :success
    assert_select "turbo-frame#basket-size-form-details [data-placeholder-en*='99']"
  end

  test "form details preview keeps a custom override out of the payload" do
    login admins(:super)
    size = basket_sizes(:medium)

    get form_details_preview_basket_sizes_path, params: {
      basket_size: {
        price: size.price,
        activity_participations_demanded_annually: size.activity_participations_demanded_annually,
        form_detail_en: "Custom copy"
      }
    }

    assert_response :success
    assert_select "turbo-frame#basket-size-form-details [data-placeholder-en*='20']"
    assert_select "turbo-frame#basket-size-form-details [data-placeholder-en=?]",
      "Custom copy",
      count: 0
  end
end
