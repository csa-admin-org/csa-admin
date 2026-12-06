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

  test "create rerenders the form when cap fails without member params" do
    assert_no_difference -> { Member.count } do
      post members_member_path
    end

    assert_response :unprocessable_entity
    assert_equal I18n.t("cap.failed_retry"), flash[:alert]
    assert_select ".member-flash-text", text: I18n.t("cap.failed_retry")
    assert_select "form[action=?]", members_member_path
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
    assert_select "legend.form-label", text: "Price reduction"
    assert_select "legend.form-label + .form-richtext", count: 0
    assert_select ".choice-title", text: "Caritas"
    assert_select ".choice-details", text: '10%, Card "Culture card" required'
    assert_select "label[for=member_waiting_price_reduction_id]" do
      assert_select "input[type=radio][value=''][checked][id=member_waiting_price_reduction_id][data-action=?]",
        "price-reduction#filter form-pricing#refresh"
      assert_select ".choice-title", text: "No reduction"
    end
    assert_select "input[type=radio][name='member[waiting_price_reduction_id]'][value=?][data-action=?][data-card-id=?][data-depot-ids='']",
      reduction.id.to_s,
      "price-reduction#filter form-pricing#refresh",
      card.id.to_s
    assert_select ".choice-title", text: "No reduction"
    assert_select "fieldset[data-price-reduction-target=card][disabled]" do
      assert_select "legend", text: "Card: Culture card"
      assert_select ".reduction-card-copy", text: "Enter the card details required for the selected reduction."
      assert_select "input[name='member[member_cards_attributes][][name]'][data-action='form-pricing#refresh']"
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

  test "new still redirects a signed-in member with screenshot=true outside development or on non-demo tenants" do
    travel_to "2024-06-07"
    Current.reset
    member = members(:john)
    session = Session.create!(
      member: member,
      email: member.emails_array.first,
      remote_addr: "127.0.0.1",
      user_agent: "Test Browser")
    get "/sessions/#{session.generate_token_for(:redeem)}"

    with_demo_tenant do
      get new_members_member_path, params: { screenshot: "true" }
    end
    assert_redirected_to members_member_path

    Rails.env.stub(:development?, true) do
      get new_members_member_path, params: { screenshot: "true" }
    end
    assert_redirected_to members_member_path
  end
end
