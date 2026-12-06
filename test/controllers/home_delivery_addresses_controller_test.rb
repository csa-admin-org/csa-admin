# frozen_string_literal: true

require "test_helper"

class HomeDeliveryAddressesControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "admin.acme.test"
    travel_to "2024-04-01"
    login admins(:super)
  end

  test "member show does not link overlay edit without write" do
    overlay = HomeDeliveryAddress.create!(
      member: members(:bob),
      name: "Valentine Schneider",
      street: "Chantemerle 16",
      zip: "2000",
      city: "Neuchatel",
      delivery_ids: [ deliveries(:monday_1).id ])
    login admins(:external)

    get member_path(members(:bob))

    assert_response :success
    assert_select "a[href=?]", edit_home_delivery_address_path(overlay), count: 0
    assert_select ".attributes-table", text: /Valentine Schneider/
  end

  test "create without deliveries saves an unused overlay" do
    assert_difference -> { HomeDeliveryAddress.count }, 1 do
      post home_delivery_addresses_path, params: {
        home_delivery_address: {
          member_id: members(:bob).id,
          name: "Valentine Schneider",
          street: "Chantemerle 16",
          zip: "2000",
          city: "Neuchatel",
          delivery_ids: [ "" ]
        }
      }
    end

    overlay = HomeDeliveryAddress.last
    assert_redirected_to member_path(members(:bob))
    assert_equal "Valentine Schneider", overlay.name
    assert_empty overlay.delivery_ids
  end

  test "creates overlay from member and redirects to member" do
    assert_difference -> { HomeDeliveryAddress.count }, 1 do
      post home_delivery_addresses_path, params: {
        home_delivery_address: {
          member_id: members(:bob).id,
          name: "Valentine Schneider",
          street: "Chantemerle 16",
          zip: "2000",
          city: "Neuchatel",
          delivery_ids: [ deliveries(:monday_1).id ]
        }
      }
    end

    overlay = HomeDeliveryAddress.last
    assert_redirected_to member_path(members(:bob))
    assert_equal "Valentine Schneider", overlay.name
    assert_equal [ deliveries(:monday_1).id ], overlay.delivery_ids
    assert_equal members(:bob).id, overlay.home_delivery_address_deliveries.first.member_id
  end

  test "update keeps past deliveries omitted from params" do
    overlay = HomeDeliveryAddress.create!(
      member: members(:bob),
      name: "Valentine Schneider",
      street: "Chantemerle 16",
      zip: "2000",
      city: "Neuchatel",
      delivery_ids: [ deliveries(:monday_1).id ])
    HomeDeliveryAddressDelivery.insert_all!([
      {
        home_delivery_address_id: overlay.id,
        delivery_id: deliveries(:monday_past_1).id,
        member_id: members(:bob).id,
        created_at: Time.current,
        updated_at: Time.current
      }
    ])

    patch home_delivery_address_path(overlay), params: {
      home_delivery_address: {
        name: "Alice Doe",
        street: overlay.street,
        zip: overlay.zip,
        city: overlay.city,
        delivery_ids: [ deliveries(:monday_1).id ]
      }
    }

    overlay.reload
    assert_redirected_to member_path(members(:bob))
    assert_equal "Alice Doe", overlay.name
    assert_includes overlay.delivery_ids, deliveries(:monday_past_1).id
  end

  test "update can drop coming deliveries" do
    overlay = HomeDeliveryAddress.create!(
      member: members(:bob),
      name: "Valentine Schneider",
      street: "Chantemerle 16",
      zip: "2000",
      city: "Neuchatel",
      delivery_ids: [ deliveries(:monday_1).id ])

    patch home_delivery_address_path(overlay), params: {
      home_delivery_address: {
        name: overlay.name,
        street: overlay.street,
        zip: overlay.zip,
        city: overlay.city,
        delivery_ids: [ "" ]
      }
    }

    overlay.reload
    assert_redirected_to member_path(members(:bob))
    assert_empty overlay.delivery_ids
  end

  test "edit renders and show returns not found" do
    overlay = HomeDeliveryAddress.create!(
      member: members(:bob),
      name: "Valentine Schneider",
      street: "Chantemerle 16",
      zip: "2000",
      city: "Neuchatel",
      delivery_ids: [ deliveries(:monday_1).id ])

    get edit_home_delivery_address_path(overlay)
    assert_response :success

    get home_delivery_address_path(overlay)
    assert_response :not_found
  end

  test "new page disables deliveries already used by another overlay" do
    HomeDeliveryAddress.create!(
      member: members(:bob),
      name: "Valentine Schneider",
      street: "Chantemerle 16",
      zip: "2000",
      city: "Neuchatel",
      delivery_ids: [ deliveries(:monday_1).id ])

    get new_home_delivery_address_path(member_id: members(:bob).id)

    assert_response :success
    assert_select "li.check_boxes input[type=checkbox][value=?][disabled]", deliveries(:monday_1).id.to_s
  end

  test "update cannot reassign the member" do
    overlay = HomeDeliveryAddress.create!(
      member: members(:bob),
      name: "Valentine Schneider",
      street: "Chantemerle 16",
      zip: "2000",
      city: "Neuchatel",
      delivery_ids: [ deliveries(:monday_1).id ])

    patch home_delivery_address_path(overlay), params: {
      home_delivery_address: {
        member_id: members(:john).id,
        name: overlay.name,
        street: overlay.street,
        zip: overlay.zip,
        city: overlay.city,
        delivery_ids: overlay.delivery_ids
      }
    }

    assert_equal members(:bob).id, overlay.reload.member_id
  end

  test "home-delivery depot next list does not link overlay edit without write" do
    overlay = HomeDeliveryAddress.create!(
      member: members(:bob),
      name: "Valentine Schneider",
      street: "Chantemerle 16",
      zip: "2000",
      city: "Neuchatel",
      delivery_ids: [ deliveries(:monday_1).id ])
    login admins(:external)

    get depot_path(depots(:home), delivery_id: deliveries(:monday_1).id)

    assert_response :success
    assert_select "a[href=?]", edit_home_delivery_address_path(overlay), count: 0
  end

  test "destroy redirects to the member" do
    overlay = HomeDeliveryAddress.create!(
      member: members(:bob),
      name: "Valentine Schneider",
      street: "Chantemerle 16",
      zip: "2000",
      city: "Neuchatel",
      delivery_ids: [ deliveries(:monday_1).id ])

    assert_difference -> { HomeDeliveryAddress.count }, -1 do
      delete home_delivery_address_path(overlay)
    end
    assert_redirected_to member_path(members(:bob))
  end
end
