# frozen_string_literal: true

require "open3"
require "test_helper"

class AdminBatchActionsControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "admin.acme.test"
  end

  test "batch actions stay openable and explain themselves until a row is selected" do
    travel_to "2024-01-01"
    login admins(:super)

    get deliveries_path

    assert_response :success
    assert_select ".batch-actions-dropdown-toggle:not([disabled])[aria-haspopup=menu][aria-controls=batch-action-menu]"
    assert_select ".batch-actions-dropdown-label",
      text: I18n.t("active_admin.batch_actions.button_label")
    assert_select "#batch-action-menu[role=menu][aria-labelledby=batch-actions-toggle]"
    assert_select "#batch-actions-disabled-hint[role=presentation][data-batch-actions-hint]",
      text: I18n.t("active_admin.batch_actions.disabled_hint")
    assert_select "input.batch-actions-toggle-all[aria-label=?]",
      I18n.t("active_admin.batch_actions.select_all")
    assert_select "input.batch-actions-resource-selection[aria-label=?]",
      I18n.t("active_admin.batch_actions.select_resource", model: Delivery.model_name.human)
    assert_select "[data-batch-action-item][data-action=open_shop][role=menuitem][aria-disabled=true][aria-describedby=batch-actions-disabled-hint]",
      text: I18n.t(
        "active_admin.batch_actions.action_label",
        title: I18n.t("active_admin.batch_actions.labels.open_shop")
      )
  end

  test "batch actions JS guards disabled actions, empty toggle-all, and label clicks" do
    output, status = Open3.capture2e(
      { "NODE_OPTIONS" => "--disable-warning=MODULE_TYPELESS_PACKAGE_JSON" },
      "node", "--test",
      Rails.root.join("test/javascript/batch_actions.test.mjs").to_s)
    assert_equal 0, status.exitstatus, output
  end

  test "future fiscal year filter shows batch actions on all scope" do
    travel_to "2024-01-01"
    login admins(:super)

    get deliveries_path, params: { q: { during_year: 2025 }, scope: :all }

    assert_response :success
    assert_select "input[name='collection_selection[]']"
    assert_select "[data-batch-action-item][data-action=destroy]" do |links|
      assert_equal I18n.t("active_admin.resources.delivery.delete_confirmation"),
        links.first["data-confirm"]
    end
    assert_select "[data-batch-action-item][data-action=open_shop]"
    assert_select "[data-batch-action-item][data-action=close_shop]"
  end

  test "batch destroy deletes the selected extra future deliveries" do
    travel_to "2024-06-01"
    login admins(:super)
    first = Delivery.create!(date: "2025-12-20")
    second = Delivery.create!(date: "2025-12-23")
    kept = deliveries(:monday_future_1)
    assert first.can_destroy?
    assert second.can_destroy?
    assert_empty first.baskets
    assert_empty second.baskets

    assert_difference -> { Delivery.count }, -2 do
      post batch_action_deliveries_path, params: {
        batch_action: "destroy",
        collection_selection: [ first.id, second.id ],
        scope: "all",
        q: { during_year: 2025 }
      }, headers: {
        "HTTP_REFERER" => deliveries_url(q: { during_year: 2025 }, scope: :all)
      }
    end

    assert_redirected_to deliveries_path(q: { during_year: 2025 }, scope: :all)
    assert_not Delivery.exists?(first.id)
    assert_not Delivery.exists?(second.id)
    assert Delivery.exists?(kept.id)
    assert flash[:notice].present?
  end

  test "batch destroy deletes a future delivery that already has baskets" do
    travel_to "2024-01-01"
    login admins(:super)
    delivery = deliveries(:monday_future_1)
    assert delivery.can_destroy?
    assert delivery.baskets.any?

    assert_difference -> { Delivery.count }, -1 do
      post batch_action_deliveries_path, params: {
        batch_action: "destroy",
        collection_selection: [ delivery.id ],
        scope: "all",
        q: { during_year: 2025 }
      }
    end

    assert_not Delivery.exists?(delivery.id)
    assert_equal 0, Basket.where(delivery_id: delivery.id).count
  end

  test "batch destroy leaves deliveries that cannot be destroyed" do
    travel_to "2024-06-01"
    login admins(:super)
    past = deliveries(:monday_1)
    future = Delivery.create!(date: "2025-12-20")
    past_baskets = past.baskets.count
    assert_not past.can_destroy?
    assert future.can_destroy?
    assert past_baskets.positive?

    assert_difference -> { Delivery.count }, -1 do
      post batch_action_deliveries_path, params: {
        batch_action: "destroy",
        collection_selection: [ past.id, future.id ],
        scope: "all",
        q: { during_year: 2025 }
      }
    end

    assert Delivery.exists?(past.id)
    assert_equal past_baskets, past.baskets.count
    assert_not Delivery.exists?(future.id)
  end

  test "batch destroy denies a selection that cannot be destroyed" do
    travel_to "2024-06-01"
    login admins(:super)
    past = deliveries(:monday_1)
    assert_not past.can_destroy?

    assert_no_difference -> { Delivery.count } do
      post batch_action_deliveries_path, params: {
        batch_action: "destroy",
        collection_selection: [ past.id ]
      }
    end

    assert_denied_batch_action
    assert Delivery.exists?(past.id)
  end

  test "read-only admin cannot batch destroy deliveries" do
    travel_to "2024-06-01"
    delivery = Delivery.create!(date: "2025-12-20")
    login admins(:external)

    assert_no_difference -> { Delivery.count } do
      post batch_action_deliveries_path, params: {
        batch_action: "destroy",
        collection_selection: [ delivery.id ],
        scope: "all",
        q: { during_year: 2025 }
      }
    end

    assert_denied_batch_action
    assert Delivery.exists?(delivery.id)
  end

  test "current fiscal year all scope does not show delivery batch selection" do
    travel_to "2024-01-01"
    login admins(:super)

    get deliveries_path, params: { q: { during_year: 2024 }, scope: :all }

    assert_response :success
    assert_select "input[name='collection_selection[]']", false
    assert_select ".batch-actions-dropdown", false
  end

  test "deliveries index shows batch destroy and selectable rows for empty future deliveries without fiscal year filter" do
    travel_to "2024-06-01"
    org(features: [])
    login admins(:super)
    past = deliveries(:monday_1)
    future_with_baskets = deliveries(:monday_10)
    future_empty = Delivery.create!(date: "2024-12-17")

    get deliveries_path, params: { scope: :all }

    assert_response :success
    assert_select "[data-batch-action-item][data-action=destroy]"
    assert_select "input#batch_action_item_#{future_empty.id}"
    assert_select "input#batch_action_item_#{past.id}", count: 0
    assert_select "input#batch_action_item_#{future_with_baskets.id}", count: 0

    login admins(:external)
    get deliveries_path, params: { scope: :all }

    assert_response :success
    assert_select "input[name='collection_selection[]']", false
    assert_select ".batch-actions-dropdown", false
  end

  test "deliveries index marks current-year deliveries with baskets as batch-destroy disabled when selectable for shop" do
    travel_to "2024-06-01"
    org(features: [ :shop ])
    login admins(:super)
    current_with_baskets = deliveries(:monday_10)
    current_empty = Delivery.create!(date: "2024-12-17")
    future_fy = deliveries(:monday_future_1)
    assert current_with_baskets.baskets.any?
    assert future_fy.baskets.any?

    get deliveries_path, params: { scope: :coming }

    assert_response :success
    assert_select "input#batch_action_item_#{current_with_baskets.id}[data-batch-actions-disabled='destroy']"
    assert_select "input#batch_action_item_#{current_empty.id}:not([data-batch-actions-disabled])"
    assert_select "input#batch_action_item_#{future_fy.id}:not([data-batch-actions-disabled])"
  end

  test "batch destroy deletes empty current-year future deliveries and skips ones with baskets or shop orders" do
    travel_to "2024-06-01"
    org(features: [ :shop ])
    login admins(:super)
    future_with_baskets = deliveries(:monday_10)
    future_empty = Delivery.create!(date: "2024-12-17")
    future_with_order = Delivery.create!(date: "2024-12-24")
    create_shop_order(member: members(:jane), delivery: future_with_order)

    assert_difference -> { Delivery.count }, -1 do
      post batch_action_deliveries_path, params: {
        batch_action: "destroy",
        collection_selection: [ future_empty.id, future_with_baskets.id, future_with_order.id ],
        scope: "all",
        q: { during_year: 2024 }
      }
    end

    assert_not Delivery.exists?(future_empty.id)
    assert Delivery.exists?(future_with_baskets.id)
    assert Delivery.exists?(future_with_order.id)
  end

  test "batch destroy denies current-year future deliveries that have baskets" do
    travel_to "2024-06-01"
    login admins(:super)
    future_with_baskets = deliveries(:monday_10)
    assert future_with_baskets.can_destroy?
    assert future_with_baskets.baskets.any?

    assert_no_difference -> { Delivery.count } do
      post batch_action_deliveries_path, params: {
        batch_action: "destroy",
        collection_selection: [ future_with_baskets.id ],
        scope: "all",
        q: { during_year: 2024 }
      }
    end

    assert_denied_batch_action
    assert Delivery.exists?(future_with_baskets.id)
  end

  test "read-only admin cannot open shop on deliveries" do
    travel_to "2024-01-01"
    org(features: [ :shop ])
    delivery = deliveries(:monday_1)
    delivery.update_column(:shop_open, false)
    login admins(:external)

    post batch_action_deliveries_path, params: {
      batch_action: "open_shop",
      collection_selection: [ delivery.id ]
    }

    assert_denied_batch_action
    assert_not delivery.reload.shop_open?
  end

  test "delivery writer can open shop on deliveries" do
    travel_to "2024-01-01"
    org(features: [ :shop ])
    delivery = deliveries(:monday_1)
    delivery.update_column(:shop_open, false)
    login admins(:super)

    post batch_action_deliveries_path, params: {
      batch_action: "open_shop",
      collection_selection: [ delivery.id ]
    }

    assert_redirected_to deliveries_path
    assert delivery.reload.shop_open?
  end

  test "read-only admin cannot make a shop product available" do
    org(features: [ :shop ])
    product = shop_products(:oil)
    product.update_column(:available, false)
    login admins(:external)

    post batch_action_shop_products_path, params: {
      batch_action: "make_available",
      collection_selection: [ product.id ],
      scope: "unavailable"
    }

    assert_denied_batch_action
    assert_not product.reload.available?
  end

  test "shop writer can make a shop product available" do
    org(features: [ :shop ])
    admins(:external).permission.update!(rights: { shop: :write })
    product = shop_products(:oil)
    product.update_column(:available, false)
    login admins(:external)

    post batch_action_shop_products_path, params: {
      batch_action: "make_available",
      collection_selection: [ product.id ],
      scope: "unavailable"
    }

    assert product.reload.available?
  end

  test "read-only admin cannot invoice shop orders" do
    org(features: [ :shop ])
    order = shop_orders(:john)
    login admins(:external)

    assert_no_difference -> { Invoice.count } do
      post batch_action_shop_orders_path, params: {
        batch_action: "invoice",
        collection_selection: [ order.id ],
        scope: "pending"
      }
    end

    assert_denied_batch_action
    assert order.reload.pending?
  end

  test "shop writer can invoice shop orders" do
    travel_to "2024-04-01"
    org(features: [ :shop ])
    admins(:external).permission.update!(rights: { shop: :write })
    order = shop_orders(:john)
    login admins(:external)

    assert_difference -> { Invoice.count }, 1 do
      post batch_action_shop_orders_path, params: {
        batch_action: "invoice",
        collection_selection: [ order.id ],
        scope: "pending"
      }
    end

    assert_not order.reload.pending?
  end

  test "read-only admin cannot hide a depot from the registration form" do
    depot = depots(:farm)
    login admins(:external)

    post batch_action_depots_path, params: {
      batch_action: "hide_from_registration_form",
      collection_selection: [ depot.id ]
    }

    assert_denied_batch_action
    assert depot.reload.visible?
  end

  test "depot writer can hide a depot from the registration form" do
    admins(:external).permission.update!(rights: { depot: :write })
    depot = depots(:farm)
    login admins(:external)

    post batch_action_depots_path, params: {
      batch_action: "hide_from_registration_form",
      collection_selection: [ depot.id ]
    }

    assert_not depot.reload.visible?
  end

  test "read-only admin cannot hide a depot from maps" do
    org(features: Current.org.features | [ :maps ])
    depot = depots(:farm)
    depot.update_columns(latitude: 46.2, longitude: 6.1, maps_visible: true)
    login admins(:external)

    post batch_action_depots_path, params: {
      batch_action: "hide_from_maps",
      collection_selection: [ depot.id ]
    }

    assert_denied_batch_action
    assert depot.reload.maps_visible?
  end

  test "depot writer can hide a depot from maps" do
    org(features: Current.org.features | [ :maps ])
    admins(:external).permission.update!(rights: { depot: :write })
    depot = depots(:farm)
    depot.update_columns(latitude: 46.2, longitude: 6.1, maps_visible: true)
    login admins(:external)

    post batch_action_depots_path, params: {
      batch_action: "hide_from_maps",
      collection_selection: [ depot.id ]
    }

    assert_not depot.reload.maps_visible?
  end

  test "read-only admin cannot batch validate activity participations" do
    travel_to "2024-07-02"
    participation = activity_participations(:john_harvest)
    login admins(:external)

    post batch_action_activity_participations_path, params: {
      batch_action: "validate",
      collection_selection: [ participation.id ]
    }

    assert_denied_batch_action
    assert participation.reload.pending?
  end

  test "activity writer can batch validate activity participations" do
    travel_to "2024-07-02"
    admins(:external).permission.update!(rights: { activity: :write })
    participation = activity_participations(:john_harvest)
    login admins(:external)

    post batch_action_activity_participations_path, params: {
      batch_action: "validate",
      collection_selection: [ participation.id ]
    }

    assert participation.reload.validated?
  end

  test "read-only admin cannot batch reject activity participations" do
    travel_to "2024-07-02"
    participation = activity_participations(:jane_harvest)
    login admins(:external)

    post batch_action_activity_participations_path, params: {
      batch_action: "reject",
      collection_selection: [ participation.id ],
      scope: "pending"
    }

    assert_denied_batch_action
    assert participation.reload.pending?
  end

  test "activity writer can batch reject activity participations" do
    travel_to "2024-07-02"
    admins(:external).permission.update!(rights: { activity: :write })
    participation = activity_participations(:jane_harvest)
    login admins(:external)

    post batch_action_activity_participations_path, params: {
      batch_action: "reject",
      collection_selection: [ participation.id ],
      scope: "pending"
    }

    assert participation.reload.rejected?
  end

  test "open_shop and close_shop batch actions are denied when shop feature is disabled" do
    travel_to "2024-01-01"
    org(features: [])
    delivery = deliveries(:monday_1)
    delivery.update_column(:shop_open, false)
    login admins(:super)

    post batch_action_deliveries_path, params: {
      batch_action: "open_shop",
      collection_selection: [ delivery.id ]
    }

    assert_denied_batch_action
    assert_not delivery.reload.shop_open

    delivery.update_column(:shop_open, true)
    post batch_action_deliveries_path, params: {
      batch_action: "close_shop",
      collection_selection: [ delivery.id ]
    }

    assert_denied_batch_action
    assert delivery.reload.shop_open
  end

  test "open_shop batch action ignores past deliveries" do
    travel_to "2024-06-01"
    org(features: [ :shop ])
    past_delivery = deliveries(:monday_1)
    past_delivery.update_column(:shop_open, false)
    login admins(:super)

    post batch_action_deliveries_path, params: {
      batch_action: "open_shop",
      collection_selection: [ past_delivery.id ]
    }

    assert_not past_delivery.reload.shop_open?
  end

  test "depot batch actions ignore discarded depots and enforce maps feature" do
    org(features: [])
    depot = depots(:bakery)
    depot.update_columns(visible: false, maps_visible: false, latitude: 46.5, longitude: 6.6)
    login admins(:super)

    post batch_action_depots_path, params: {
      batch_action: "show_on_maps",
      collection_selection: [ depot.id ]
    }
    assert_denied_batch_action
    assert_not depot.reload.maps_visible?

    depot.update_column(:maps_visible, true)
    post batch_action_depots_path, params: {
      batch_action: "hide_from_maps",
      collection_selection: [ depot.id ]
    }
    assert_denied_batch_action
    assert depot.reload.maps_visible?

    depot.discard
    post batch_action_depots_path, params: {
      batch_action: "show_in_registration_form",
      collection_selection: [ depot.id ]
    }
    assert_not depot.reload.visible?
  end

  test "shop product batch actions ignore discarded products" do
    org(features: [ :shop ])
    product = shop_products(:oil)
    product.update_column(:available, false)
    product.discard
    login admins(:super)

    post batch_action_shop_products_path, params: {
      batch_action: "make_available",
      collection_selection: [ product.id ]
    }

    assert_not product.reload.available?
  end

  test "shop order batch invoice is denied when organization has no IBAN" do
    travel_to "2024-04-01"
    org(features: [ :shop ], iban: nil)
    order = create_shop_order(member: members(:jane), delivery: deliveries(:monday_1))
    login admins(:super)

    assert_no_difference -> { Invoice.count } do
      post batch_action_shop_orders_path, params: {
        batch_action: "invoice",
        collection_selection: [ order.id ]
      }
    end

    assert_denied_batch_action
    assert order.reload.pending?
  end

  private

  def assert_denied_batch_action
    assert_response :redirect
    assert flash[:alert].present?
  end
end
