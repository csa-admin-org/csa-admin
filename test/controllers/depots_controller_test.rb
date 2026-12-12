# frozen_string_literal: true

require "test_helper"

class DepotsControllerTest < ActionDispatch::IntegrationTest
  setup do
    travel_to "2024-05-01"
    host! "admin.acme.test"
  end

  def with_geocoding_enabled
    previous = Rails.application.config.x.geocoding.enabled
    Rails.application.config.x.geocoding.enabled = true
    yield
  ensure
    Rails.application.config.x.geocoding.enabled = previous
  end

  def stub_geocoding_results(coordinates, addresses: nil)
    result = Struct.new(:coordinates).new(coordinates)
    original = Geocoding::Nominatim.method(:search)
    Geocoding::Nominatim.define_singleton_method(:search) do |address|
      addresses << address if addresses
      [ result ]
    end
    yield
  ensure
    Geocoding::Nominatim.define_singleton_method(:search, original)
  end

  test "edit renders accessible depot map region and geocode status" do
    org(features: Current.org.features | [ :maps ])
    login admins(:super)

    get edit_depot_path(depots(:farm))

    assert_response :success
    assert_select ".depot-coordinate-map[role='region'][aria-label=?]",
      I18n.t("maps.admin_depot_map.title")
    assert_select "[data-depot-coordinate-map-target='geocodeStatus'][role='status']"
  end

  test "enabled maps feature shows depot map filters" do
    org(features: Current.org.features | [ :maps ])
    login admins(:super)

    get depots_path

    assert_response :success
    assert_includes @response.body, Depot.human_attribute_name(:maps_visible)
    assert_includes @response.body, I18n.t("active_admin.filters.labels.with_map_coordinates", locale: admins(:super).language)
  end

  test "depot show and edit coordinate map pass dark MapLibre style URL" do
    org(features: Current.org.features | [ :maps ], maps_style: "positron")
    depot = depots(:farm)
    depot.update_columns(latitude: 46.992979, longitude: 6.931932)
    login admins(:super)

    get depot_path(depot)
    assert_response :success
    assert_select "[data-controller='depot-coordinate-map'][data-depot-coordinate-map-style-url-value='https://tiles.openfreemap.org/styles/positron'][data-depot-coordinate-map-dark-style-url-value='https://tiles.openfreemap.org/styles/dark']"

    org(maps_style: "fiord")
    get edit_depot_path(depot)
    assert_response :success
    assert_select "[data-controller='depot-coordinate-map'][data-depot-coordinate-map-style-url-value='https://tiles.openfreemap.org/styles/fiord'][data-depot-coordinate-map-dark-style-url-value='https://tiles.openfreemap.org/styles/fiord']"
  end

  test "manual depot geocoding is only available when maps are enabled" do
    org(features: Current.org.features - [ :maps ])
    login admins(:super)

    post geocode_depot_path(depots(:farm))

    assert_response :not_found
  end

  test "manual depot geocoding updates coordinates immediately" do
    org(features: Current.org.features | [ :maps ])
    depot = depots(:farm)
    depot.update_columns(latitude: nil, longitude: nil)
    login admins(:super)

    with_geocoding_enabled do
      stub_geocoding_results([ 47.103928, 6.832534 ]) do
        post geocode_depot_path(depot)
      end
    end

    assert_redirected_to edit_depot_path(depot)
    assert_in_delta 47.103928, depot.reload.latitude.to_f
    assert_in_delta 6.832534, depot.longitude.to_f
  end

  test "inline depot geocoding uses current form address without saving" do
    org(features: Current.org.features | [ :maps ])
    depot = depots(:farm)
    depot.update_columns(latitude: nil, longitude: nil, street: "Old street", zip: "1000", city: "Old city")
    addresses = []
    login admins(:super)

    with_geocoding_enabled do
      stub_geocoding_results([ 46.995174, 6.924219 ], addresses: addresses) do
        post geocode_depot_path(depot, format: :json), params: {
          depot: {
            street: "Route des Falaises 1",
            zip: "2000",
            city: "Neuchâtel"
          }
        }, as: :json
      end
    end

    assert_response :success
    payload = response.parsed_body
    assert_in_delta 46.995174, payload["latitude"]
    assert_in_delta 6.924219, payload["longitude"]
    assert_match(/Route des Falaises 1, 2000 Neuchâtel/, addresses.first)
    assert_nil depot.reload.latitude
    assert_nil depot.longitude
    assert_equal "Old street", depot.street
  end

  test "form details preview follows the form price and address" do
    login admins(:super)
    cycle = delivery_cycles(:mondays)

    get form_details_preview_depots_path, params: {
      depot: {
        price: 7,
        street: "1 Rue",
        zip: "1000",
        city: "Lausanne",
        delivery_cycle_ids: [ cycle.id ]
      }
    }

    assert_response :success
    assert_select "turbo-frame#depot-form-details [data-placeholder-en*='7']"
    assert_select "turbo-frame#depot-form-details [data-placeholder-en*='1 Rue']"
  end

  test "form details preview keeps empty cycle ids empty" do
    login admins(:super)

    get form_details_preview_depots_path, params: {
      depot: {
        price: 7,
        street: "1 Rue",
        zip: "1000",
        city: "Lausanne",
        delivery_cycle_ids: []
      }
    }

    assert_response :success
    assert_select "turbo-frame#depot-form-details [data-placeholder-en*='1 Rue']"
  end

  test "read-only admin cannot move depots, move depot members, or geocode" do
    org(features: [ :maps ])
    depot = depots(:bakery)
    delivery = deliveries(:monday_1)
    login admins(:external)

    patch move_to_depot_path(depot), params: { delivery_id: delivery.id, position: 1 }
    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]

    patch move_member_to_depot_path(depot), params: {
      delivery_id: delivery.id, member_id: members(:john).id, position: 1
    }
    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]

    post geocode_depot_path(depot)
    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]
  end

  test "depot writer cannot mutate a discarded depot via member actions" do
    org(features: [ :maps ])
    admins(:external).permission.update!(rights: { depot: :write })
    depot = depots(:bakery)
    depot.discard
    delivery = deliveries(:monday_1)
    login admins(:external)

    patch move_to_depot_path(depot), params: { delivery_id: delivery.id, position: 1 }
    assert_response :not_found

    patch move_member_to_depot_path(depot), params: {
      delivery_id: delivery.id, member_id: members(:john).id, position: 1
    }
    assert_response :not_found

    post geocode_depot_path(depot)
    assert_response :not_found
  end
end
