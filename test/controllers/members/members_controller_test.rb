# frozen_string_literal: true

require "test_helper"

class Members::MembersControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "members.acme.test"
  end

  test "new renders a saved paragraph" do
    Current.org.member_form_subtitle = "<p>Saved note</p><h2>Heading</h2><script>alert(1)</script>"
    Current.org.save!

    get new_members_member_path

    assert_response :success
    assert_select "p", text: "Saved note"
    assert_select "h2", text: "Heading"
    assert_select "script", text: "alert(1)", count: 0
  end

  test "new succeeds when nested member params are empty" do
    get new_members_member_path, params: { member: {} }

    assert_response :success
  end

  test "create rerenders the form when cap fails" do
    assert_no_difference -> { Member.count } do
      post members_member_path
    end

    assert_response :unprocessable_entity
    assert_equal I18n.t("cap.failed_retry"), flash[:alert]
    assert_select ".member-flash-text", text: I18n.t("cap.failed_retry")
    assert_select "form[action=?]", members_member_path

    assert_no_difference -> { Member.count } do
      post members_member_path, params: {
        member: {
          name: "Jane Doe",
          emails: "jane@doe.com",
          waiting_basket_size_id: "0"
        }
      }
    end

    assert_response :unprocessable_entity
    assert_equal I18n.t("cap.failed_retry"), flash[:alert]
    assert_select "input[name='member[name]'][value='Jane Doe']"
  end

  test "new renders required card fields for a visible reduction" do
    org(features: Current.org.features | [ "price_reductions" ])
    card = PriceReductionCard.create!(
      names: { "en" => "Culture card" },
      require_name: true,
      require_number: true,
      require_expires_on: true)
    reduction = PriceReduction.create!(
      names: { "en" => "Caritas" },
      percentage: 10,
      price_reduction_card: card,
      visible: true)

    get new_members_member_path

    assert_response :success
    assert_select ".choice-title", text: "Caritas"
    assert_select ".choice-details", text: '10%, Card "Culture card" required'
    assert_select "input[type=radio][value=''][checked][id=member_waiting_price_reduction_id]"
    assert_select "input[type=radio][name='member[waiting_price_reduction_id]'][value=?][data-card-id=?]",
      reduction.id.to_s,
      card.id.to_s
    assert_select "fieldset[data-price-reduction-target=card][disabled]" do
      assert_select "legend", text: "Card: Culture card"
      assert_select "input[name='member[member_cards_attributes][][name]']"
      assert_select "input[name='member[member_cards_attributes][][number]']"
      assert_select "input[name='member[member_cards_attributes][][expires_on]']"
      assert_select "input[name='member[member_cards_attributes][][price_reduction_card_id]'][value=?]", card.id.to_s
    end
  end

  test "new ignores a hidden reduction and cards that were not selected" do
    org(features: Current.org.features | [ "price_reductions" ])
    card = PriceReductionCard.create!(
      names: { "en" => "Culture card" },
      require_name: true,
      require_number: true,
      require_expires_on: true)
    hidden = PriceReduction.create!(
      names: { "en" => "Hidden" },
      percentage: 20,
      price_reduction_card: card,
      visible: false)
    visible = PriceReduction.create!(
      names: { "en" => "Caritas" },
      percentage: 10,
      visible: true)

    get new_members_member_path, params: {
      member: {
        waiting_price_reduction_id: hidden.id,
        member_cards_attributes: [
          { price_reduction_card_id: card.id, name: "Should not stick" }
        ]
      }
    }

    assert_response :success
    assert_select "input[type=radio][name='member[waiting_price_reduction_id]'][value=?]", hidden.id.to_s, count: 0
    assert_select "input[type=radio][name='member[waiting_price_reduction_id]'][value=?]:not([checked])", visible.id.to_s
    assert_select "input[name='member[member_cards_attributes][][name]'][value='Should not stick']", count: 0
  end

  test "new keeps a visible reduction and its card" do
    org(features: Current.org.features | [ "price_reductions" ])
    card = PriceReductionCard.create!(
      names: { "en" => "Culture card" },
      require_name: true)
    reduction = PriceReduction.create!(
      names: { "en" => "Caritas" },
      percentage: 10,
      price_reduction_card: card,
      visible: true)

    get new_members_member_path, params: {
      member: {
        waiting_price_reduction_id: reduction.id,
        member_cards_attributes: {
          "0" => { price_reduction_card_id: card.id, name: "Ada" }
        }
      }
    }

    assert_response :success
    assert_select "input[type=radio][name='member[waiting_price_reduction_id]'][value=?][checked]", reduction.id.to_s
    assert_select "input[name='member[member_cards_attributes][][name]'][value=Ada]"
  end

  test "new omits a delivery cycle with no deliveries in the membership start year" do
    travel_to "2024-07-01"
    Current.reset
    empty_cycle = create_delivery_cycle(
      names: { en: "Early Season" },
      wdays: [ 4 ],
      last_cweek: 14,
      depots: Depot.kept.to_a)

    get new_members_member_path

    assert_response :success
    assert_equal 0, empty_cycle.deliveries_count_for(Delivery.next.fy_year)
    assert_select "input[type=radio][name='member[waiting_delivery_cycle_id]'][value=?]",
      empty_cycle.id, count: 0
    assert_select "input[type=radio][name='member[waiting_delivery_cycle_id]']"
  end

  test "new renders no delivery cycle choices when none have start-year deliveries" do
    travel_to "2024-07-01"
    Current.reset
    DeliveryCycle.kept.find_each do |cycle|
      cycle.update_column(:deliveries_counts, {
        Delivery.next.fy_year.to_s => 0,
        Current.fy_year.to_s => 12
      })
    end

    get new_members_member_path

    assert_response :success
    assert_select "input[name='member[waiting_delivery_cycle_id]']", count: 0
  end

  test "new omits a depot whose cycles have no deliveries in the membership start year" do
    travel_to "2024-07-01"
    Current.reset
    empty_cycle = create_delivery_cycle(
      names: { en: "Early Season" },
      wdays: [ 4 ],
      last_cweek: 14)
    depot = Depot.create!(
      name: "Seasonal only",
      city: "City",
      zip: "1000",
      price: 0,
      delivery_cycles: [ empty_cycle ])

    get new_members_member_path

    assert_response :success
    assert_select "input[type=radio][name='member[waiting_depot_id]'][value=?]",
      depot.id, count: 0
    assert_select "input[type=radio][name='member[waiting_depot_id]']"
  end

  test "new renders public registration form with bundled logo when screenshot=true in development even if signed in" do
    travel_to "2024-06-07"
    Current.reset
    blob = ActiveStorage::Blob.create_and_upload!(
      io: file_fixture("logo-valid.png").open,
      filename: "logo.png",
      content_type: "image/png")
    Current.org.logo.attach(blob)
    Current.org.save!

    with_demo_tenant do
      with_env("ASSET_HOST" => "https://cdn.csa-admin.test", "AUTO_SIGN_IN_ADMIN_EMAIL" => "admin@example.com") do
        Rails.env.stub(:development?, true) do
          get members_deliveries_path
          assert_response :success

          get new_members_member_path
          assert_redirected_to members_member_path

          assert_no_difference -> { Session.member.count } do
            get new_members_member_path, params: { screenshot: "true" }
          end
          assert_response :success
          assert_select "img.member-guest-logo[src*='/assets/logo']"
          assert_select "img.member-guest-logo[src*='/logos/']", count: 0
          assert_select "input[name='member[name]']:not([value])"
          assert_select "form[data-form-pricing-url-value=?]", new_members_member_url(screenshot: "true")
          assert_select "input[name='cap-token']", count: 0

          assert_no_difference -> { Session.member.count } do
            get members_deliveries_path, params: { screenshot: "true" }
          end
          assert_response :success
        end
      end
    end
  end

  test "new renders cap token and plain pricing url without screenshot=true" do
    with_demo_tenant do
      Rails.env.stub(:development?, true) do
        get new_members_member_path
      end
    end

    assert_response :success
    assert_select "form[data-form-pricing-url-value=?]", new_members_member_url
    assert_select "input[name='cap-token']"
  end

  test "new still redirects a signed-in member with or without screenshot=true outside demo/development" do
    travel_to "2024-06-07"
    Current.reset
    login(members(:john))

    get new_members_member_path
    assert_redirected_to members_member_path

    with_demo_tenant do
      get new_members_member_path, params: { screenshot: "true" }
    end
    assert_redirected_to members_member_path

    Rails.env.stub(:development?, true) do
      get new_members_member_path, params: { screenshot: "true" }
    end
    assert_redirected_to members_member_path
  end

  test "new renders form options according to organization settings and query params" do
    travel_to "2024-01-01"
    org(
      billing_year_divisions: [ 12 ],
      member_form_complement_quantities: true)
    Current.org.update!(member_form_extra_text: "Special rules")
    depots(:farm).update!(member_order_priority: 0)
    depots(:home).update!(member_order_priority: 1)
    depots(:bakery).update!(member_order_priority: 2)

    get new_members_member_path, params: {
      basket_size_id: small_id,
      basket_complements: { eggs_id => 1, bread_id => 2 }
    }

    assert_response :success
    assert_select "#member_waiting_billing_year_division_input", count: 0
    assert_match "Each member also pays an annual fee", response.body
    assert_match "Special rules", response.body
    depot_ids = css_select(".member_waiting_depot_id input[type=radio]").map { |el| el["value"].to_i }
    assert_equal [ farm_id, home_id, bakery_id ], depot_ids
    assert_select "input[name='member[waiting_basket_size_id]'][value='#{small_id}'][checked]"
    assert_select "input[name='member[members_basket_complements_attributes][0][basket_complement_id]'][value='#{bread_id}']"
    assert_select "input[name='member[members_basket_complements_attributes][0][quantity]'][value='2']"
    assert_select "input[name='member[members_basket_complements_attributes][1][basket_complement_id]'][value='#{eggs_id}']"
    assert_select "input[name='member[members_basket_complements_attributes][1][quantity]'][value='1']"

    org(
      member_form_extra_text_only: true,
      features: Current.org.features - [ :annual_fee, :shares ],
      annual_fee: nil,
      share_price: nil)
    get new_members_member_path

    assert_response :success
    assert_no_match "Each member also pays an annual fee", response.body
    assert_match "Special rules", response.body
    assert_select "input[name='member[waiting_basket_size_id]'][value='0']", count: 0
  end

  test "new renders price extra, delivery cycle, and depot filter thresholds" do
    travel_to "2024-01-01"
    org(basket_price_extras: [ "0", "1", "2" ])
    get new_members_member_path
    assert_response :success
    assert_select "input[type=radio][name='member[waiting_basket_price_extra]']"
    assert_select "select[name='member[waiting_basket_price_extra]']", count: 0
    assert_select "input[data-form-depot-filter-target='input']", count: 0

    org(basket_price_extras: (0..8).map(&:to_s))
    7.times do |i|
      DeliveryCycle.create!(
        name: "Cycle #{i}",
        periods_attributes: [ { from_fy_month: 1, to_fy_month: 12 } ])
    end
    Depot.kept.each { |d| d.update!(delivery_cycles: DeliveryCycle.kept) }
    group = DepotGroup.create!(name: "Downtown")
    6.times do |i|
      Depot.create!(
        name: "Downtown Depot #{i}",
        city: "Metropolis",
        zip: "200#{i}",
        price: 0,
        group: group)
    end

    get new_members_member_path
    assert_response :success
    assert_select "select[name='member[waiting_basket_price_extra]']"
    assert_select "input[type=radio][name='member[waiting_basket_price_extra]']", count: 0
    assert_select "select[name='member[waiting_delivery_cycle_id]']"
    assert_select "input[type=radio][name='member[waiting_delivery_cycle_id]']", count: 0
    assert_select "input[data-form-depot-filter-target='input']"
    assert_select "[data-depot-group-header] .form-group-legend", text: "Downtown"
  end

  test "new renders depot map markers only when feature and setting are enabled" do
    travel_to "2024-01-01"
    depots(:farm).update!(visible: true, maps_visible: true, latitude: 46.992979, longitude: 6.931932)
    depots(:bakery).update!(visible: true, maps_visible: true, latitude: 46.993979, longitude: 6.932932)
    depots(:home).update!(visible: true, maps_visible: false, latitude: 46.994979, longitude: 6.933932)

    org(features: Current.org.features - [ :maps ], member_form_depot_map: true)
    get new_members_member_path
    assert_response :success
    assert_select "[data-controller~='depot-map']", count: 0

    org(features: Current.org.features | [ :maps ], member_form_depot_map: false)
    get new_members_member_path
    assert_response :success
    assert_select "[data-controller~='depot-map']", count: 0

    org(features: Current.org.features | [ :maps ], member_form_depot_map: true)
    get new_members_member_path
    assert_response :success
    map = css_select("[data-controller~='depot-map']").first
    markers = JSON.parse(map["data-depot-map-markers-value"])
    assert_equal [ depots(:farm).id, depots(:bakery).id ].sort, markers.map { |m| m["id"] }.sort
    assert_equal "https://tiles.openfreemap.org/styles/dark", map["data-depot-map-dark-style-url-value"]

    org(maps_style: "fiord", member_form_mode: "shop", terms_of_service_urls: {})
    get new_members_member_path
    assert_response :success
    shop_map = css_select("[data-controller~='depot-map']").first
    assert_equal "https://tiles.openfreemap.org/styles/fiord", shop_map["data-depot-map-dark-style-url-value"]
  end

  test "create validates required form modes" do
    travel_to "2024-01-01"
    org(member_profession_form_mode: "hidden", member_come_from_form_mode: "required")

    get new_members_member_path
    assert_response :success
    assert_select "input[name='member[profession]']", count: 0
    assert_select "textarea[name='member[come_from]'][required]"

    assert_no_difference -> { Member.count } do
      post members_member_path, params: {
        "cap-token" => cap_token,
        member: {
          name: "Ryan Doe",
          street: "Nowhere street 2",
          zip: "2042",
          city: "Moon City",
          country_code: "CH",
          emails: "ryan@doe.com",
          phones: "077 142 42 42",
          waiting_basket_size_id: "0",
          terms_of_service: "1"
        }
      }
    end

    assert_response :unprocessable_entity
    assert_select ".member_come_from .error", text: /can't be blank/
  end

  test "show redirects logged-in member based on active features and state" do
    travel_to "2024-01-01"

    login(members(:john))
    get members_member_path
    assert_redirected_to members_deliveries_path
    delete members_logout_path

    martha = members(:martha)
    login(martha)
    get members_member_path
    assert_redirected_to members_activity_participations_path

    martha.update!(shop_depot_id: farm_id)
    deliveries(:monday_1).update!(shop_open: true)
    get members_member_path
    assert_redirected_to members_shop_path

    org(features: [])
    get members_member_path
    assert_redirected_to members_billing_path
    delete members_logout_path

    org(features: [ :activity ])
    login(members(:mary))
    get members_member_path
    assert_redirected_to members_activity_participations_path
  end

  test "new uses compact guest registration layout, h2 section headings, and rich-text wrappers" do
    travel_to "2024-01-01"
    Current.org.update!(
      member_form_subtitle_en: "<h1>Welcome</h1><p>Join our CSA</p>",
      member_form_extra_text_en: "<p>Extra farm info</p>")

    get new_members_member_path
    assert_response :success
    assert_select ".member-guest.is-registration"
    assert_select ".form-lead > .rich-text", text: /Join our CSA/
    assert_select ".form-lead > p", count: 0
    assert_select ".form-copy .rich-text", text: /Extra farm info/
    assert_select "[data-form-section-nav-target='section'] > h2.form-legend", count: 4
    assert_select "[data-form-section-nav-target='section'] > h2.form-legend", text: "Additional information"
    assert_select "legend" do |legends|
      legends.each { |legend| assert legend.ancestors("fieldset").any?, "Found bare <legend> outside <fieldset>: #{legend.to_html}" }
    end
  end

  test "create rejects a delivery cycle not linked to the chosen depot and disables invalid select options on rerender" do
    travel_to "2024-01-01"
    extra_cycles = 5.times.map do |i|
      create_delivery_cycle(
        names: { en: "Extra Cycle #{i}" },
        wdays: [ 1 ],
        depots: [ depots(:bakery) ])
    end
    farm_cycles = [ delivery_cycles(:mondays), delivery_cycles(:all) ]
    bakery_only_cycle = extra_cycles.first
    depots(:farm).update!(delivery_cycles: farm_cycles)
    Current.reset

    assert_no_difference -> { Member.count } do
      post members_member_path, params: {
        "cap-token" => cap_token,
        member: {
          name: "Ryan Doe",
          street: "Nowhere street 2",
          zip: "2042",
          city: "Moon City",
          country_code: "CH",
          emails: "ryan@doe.com",
          phones: "077 142 42 42",
          waiting_basket_size_id: small_id,
          waiting_depot_id: farm_id,
          waiting_delivery_cycle_id: bakery_only_cycle.id,
          waiting_billing_year_division: 1,
          terms_of_service: "1"
        }
      }
    end

    assert_response :unprocessable_entity
    assert_select ".member_waiting_delivery_cycle_id .error",
      text: /is not available for the selected depot/
    assert_select "select[name='member[waiting_delivery_cycle_id]']:not([disabled])"
    farm_cycles.each do |cycle|
      assert_select "select[name='member[waiting_delivery_cycle_id]'] option[value='#{cycle.id}']:not([disabled])"
    end
    assert_select "select[name='member[waiting_delivery_cycle_id]'] option[value='#{bakery_only_cycle.id}'][disabled]"
  end

  test "create rerender on cap failure disables delivery cycle select options not belonging to selected depot" do
    travel_to "2024-01-01"
    extra_cycles = 5.times.map do |i|
      create_delivery_cycle(
        names: { en: "Extra Cycle #{i}" },
        wdays: [ 1 ],
        depots: [ depots(:bakery) ])
    end
    depots(:farm).update!(delivery_cycles: [ delivery_cycles(:mondays) ])
    Current.reset

    post members_member_path, params: {
      member: {
        name: "Ryan Doe",
        waiting_basket_size_id: small_id,
        waiting_depot_id: farm_id,
        waiting_delivery_cycle_id: delivery_cycles(:mondays).id
      }
    }

    assert_response :unprocessable_entity
    assert_select "select[name='member[waiting_delivery_cycle_id]'] option[value='#{delivery_cycles(:mondays).id}']:not([disabled])"
    assert_select "select[name='member[waiting_delivery_cycle_id]'] option[value='#{extra_cycles.first.id}'][disabled]"
  end

  test "create rejects unauthenticated re-registration with extra email without modifying existing member" do
    travel_to "2024-01-01"
    admin = admins(:ultra)
    admin.update!(notifications: %w[ new_registration ])
    victim = members(:mary)

    assert_no_difference -> { Member.count } do
      post members_member_path, params: {
        "cap-token" => cap_token,
        member: {
          name: "Attacker",
          street: "Nowhere street 2",
          zip: "2042",
          city: "Moon City",
          country_code: "CH",
          emails: "attacker@attacker.test, #{victim.emails_array.first}",
          phones: "077 142 42 42",
          waiting_basket_size_id: "0",
          terms_of_service: "1"
        }
      }
    end

    assert_response :unprocessable_entity
    assert_select ".form-alert"
    victim.reload
    assert_equal "inactive", victim.state
    assert_equal [ "mary@doe.com" ], victim.emails_array
    assert_equal "Mary", victim.name

    perform_enqueued_jobs
    assert_empty AdminMailer.deliveries
  end

  test "form_choices_limiter_controller filters select and radio choices on connect and pageshow" do
    output, status = Open3.capture2e(
      { "NODE_OPTIONS" => "--disable-warning=MODULE_TYPELESS_PACKAGE_JSON" },
      "node", "--test",
      Rails.root.join("test/javascript/form_choices_limiter_controller.test.mjs").to_s)
    assert_equal 0, status.exitstatus, output
  end

  test "new hides waiting_basket_quantity when setting is off and shows it with max 9 when enabled including single basket size" do
    travel_to "2024-01-01"
    org(member_form_basket_quantity: false, member_form_complement_quantities: true)

    get new_members_member_path
    assert_response :success
    assert_select "input[name='member[waiting_basket_quantity]']", count: 0
    assert_select "input[name='member[members_basket_complements_attributes][0][quantity]'][min='0'][max='9']"

    org(member_form_basket_quantity: true)
    BasketSize.where.not(id: small_id).update_all(visible: false)

    get new_members_member_path, params: { basket_quantity: 5 }
    assert_response :success
    assert_select "input[name='member[waiting_basket_size_id]'][value='#{small_id}']"
    assert_select "input[name='member[waiting_basket_quantity]'][min='1'][max='9'][value='1']"
  end

  test "new live pricing includes waiting_basket_quantity only when setting is enabled" do
    travel_to "2024-01-01"
    params = {
      member: {
        waiting_basket_size_id: small_id,
        waiting_basket_quantity: 3,
        waiting_depot_id: farm_id,
        waiting_delivery_cycle_id: mondays_id
      }
    }

    org(member_form_basket_quantity: false)
    get new_members_member_path, params: params
    assert_response :success
    assert_select "turbo-frame#pricing .pricing-amount", text: /100\.00/

    org(member_form_basket_quantity: true)
    get new_members_member_path, params: params
    assert_response :success
    assert_select "turbo-frame#pricing .pricing-amount", text: /300\.00/
  end

  test "create ignores waiting_basket_quantity when setting is off and validates 1..9 when enabled" do
    travel_to "2024-01-01"
    base_member = {
      name: "Qty Tester",
      street: "Nowhere street 2",
      zip: "2042",
      city: "Moon City",
      country_code: "CH",
      emails: "qty@doe.com",
      phones: "077 142 42 42",
      waiting_basket_size_id: small_id,
      waiting_depot_id: farm_id,
      waiting_delivery_cycle_id: mondays_id,
      waiting_billing_year_division: 1,
      terms_of_service: "1"
    }

    org(member_form_basket_quantity: false)
    assert_difference -> { Member.count }, 1 do
      post members_member_path, params: {
        "cap-token" => cap_token,
        member: base_member.merge(waiting_basket_quantity: 4)
      }
    end
    assert_nil Member.last.waiting_basket_quantity

    org(member_form_basket_quantity: true)
    [ 0, 10, "1.5", "" ].each do |invalid_qty|
      assert_no_difference -> { Member.count } do
        post members_member_path, params: {
          "cap-token" => cap_token,
          member: base_member.merge(emails: "qty2@doe.com", waiting_basket_quantity: invalid_qty)
        }
      end
      assert_response :unprocessable_entity
      assert_select ".member_waiting_basket_quantity .error"
      if invalid_qty.present?
        assert_select "input[name='member[waiting_basket_quantity]'][value='#{invalid_qty}']"
      end
    end

    assert_difference -> { Member.count }, 1 do
      post members_member_path, params: {
        "cap-token" => cap_token,
        member: base_member.merge(emails: "qty3@doe.com", waiting_basket_quantity: 3)
      }
    end
    assert_equal 3, Member.last.waiting_basket_quantity

    assert_difference -> { Member.count }, 1 do
      post members_member_path, params: {
        "cap-token" => cap_token,
        member: base_member.merge(
          emails: "support-qty@doe.com",
          waiting_basket_size_id: "0",
          waiting_basket_quantity: 3)
      }
    end
    assert_nil Member.last.waiting_basket_quantity
  end

  test "create rejects complement quantity above 9 and preserves error on rerender" do
    travel_to "2024-01-01"
    org(member_form_complement_quantities: true)

    assert_no_difference -> { Member.count } do
      post members_member_path, params: {
        "cap-token" => cap_token,
        member: {
          name: "Complement Cap",
          street: "Nowhere street 2",
          zip: "2042",
          city: "Moon City",
          country_code: "CH",
          emails: "comp-cap@doe.com",
          phones: "077 142 42 42",
          waiting_basket_size_id: small_id,
          waiting_depot_id: farm_id,
          waiting_delivery_cycle_id: mondays_id,
          waiting_billing_year_division: 1,
          terms_of_service: "1",
          members_basket_complements_attributes: {
            "0" => { basket_complement_id: bread_id, quantity: 10 }
          }
        }
      }
    end

    assert_response :unprocessable_entity
    assert_select ".quantity .error", text: /less than or equal to 9/
    assert_select "input[name='member[members_basket_complements_attributes][0][quantity]'][value='10']"

    assert_no_difference -> { Member.count } do
      post members_member_path, params: {
        "cap-token" => cap_token,
        member: {
          name: "Complement Fraction",
          street: "Nowhere street 2",
          zip: "2042",
          city: "Moon City",
          country_code: "CH",
          emails: "comp-frac@doe.com",
          phones: "077 142 42 42",
          waiting_basket_size_id: small_id,
          waiting_depot_id: farm_id,
          waiting_delivery_cycle_id: mondays_id,
          waiting_billing_year_division: 1,
          terms_of_service: "1",
          members_basket_complements_attributes: {
            "0" => { basket_complement_id: bread_id, quantity: "0.5" }
          }
        }
      }
    end

    assert_response :unprocessable_entity
    assert_select ".quantity .error", text: /must be an integer/
    assert_select "input[name='member[members_basket_complements_attributes][0][quantity]'][value='0.5']"
  end

  test "authenticated re-registration clamps last membership basket_quantity above 9 to 9" do
    travel_to "2024-01-01"
    org(member_form_basket_quantity: true)
    member = members(:mary)
    create_membership(
      member: member,
      basket_size: basket_sizes(:small),
      basket_quantity: 12,
      depot: depots(:farm),
      delivery_cycle: delivery_cycles(:mondays),
      started_on: "2023-01-01",
      ended_on: "2023-12-31")
    login(member)

    get new_members_member_path
    assert_response :success
    assert_select "input[name='member[waiting_basket_quantity]'][value='9']"
  end
end
