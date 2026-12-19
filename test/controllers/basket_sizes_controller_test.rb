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

  test "edit collapses availability section when weeks are blank" do
    login admins(:super)
    size = basket_sizes(:small)
    size.update!(first_cweek: nil, last_cweek: nil)

    get edit_basket_size_path(size)

    assert_response :success
    assert_select "fieldset.inputs.is-collapsible details.fieldset-details:not([open])" do
      assert_select "summary.fieldset-title", text: "Availability"
      assert_select ".fieldset-body .description", text: /Leave blank in most cases/
    end
    assert_select "summary", text: /Advanced/, count: 0
  end

  test "edit expands availability section when either week is set" do
    login admins(:super)
    size = basket_sizes(:small)

    size.update!(first_cweek: 14, last_cweek: nil)
    get edit_basket_size_path(size)
    assert_response :success
    assert_select "fieldset.inputs.is-collapsible details.fieldset-details[open]"

    size.update!(first_cweek: nil, last_cweek: 52)
    get edit_basket_size_path(size)
    assert_response :success
    assert_select "fieldset.inputs.is-collapsible details.fieldset-details[open]"
  end

  test "update reopens availability section on validation errors" do
    login admins(:super)
    size = basket_sizes(:small)

    patch basket_size_path(size), params: {
      basket_size: { first_cweek: 99 }
    }

    assert_response :unprocessable_entity
    assert_select "fieldset.inputs.is-collapsible details.fieldset-details[open]"
    assert_select "#basket_size_first_cweek_input .inline-errors"
  end
end
