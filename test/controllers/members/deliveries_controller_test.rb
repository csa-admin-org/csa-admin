# frozen_string_literal: true

require "test_helper"

class Members::DeliveriesControllerTest < ActionDispatch::IntegrationTest
  setup { host! "members.acme.test" }

  test "past basket contents stay one query as baskets are added" do
    travel_to "2024-06-07"
    org(
      features: Current.org.features | [ :basket_content ],
      basket_content_member_visible: true,
      basket_content_member_visible_hours_before: 12,
      basket_content_member_display_quantity: true)
    create_basket_content(
      delivery: deliveries(:thursday_7),
      product: basket_content_products(:carrots),
      basket_size_ids_quantities: { large_id => 1000 },
      depots: Depot.all,
      unit: "kg")
    create_basket_content(
      delivery: deliveries(:thursday_8),
      product: basket_content_products(:cucumbers),
      basket_size_ids_quantities: { large_id => 3 },
      depots: Depot.all,
      unit: "pc")
    create_basket_content(
      delivery: deliveries(:thursday_9),
      product: basket_content_products(:carrots),
      basket_size_ids_quantities: { large_id => 500 },
      depots: Depot.all,
      unit: "kg")
    login(members(:jane))

    queries = capture_selects {
      get members_deliveries_path(all_past_deliveries: true)
    }

    assert_response :success
    past_baskets = css_select("#past_deliveries .basket").size
    assert_operator past_baskets, :>, 3
    assert_select "details.basket-contents-details", count: 3
    assert_equal 1, queries["basket_contents"].size, queries["basket_contents"].join("\n")
    assert_equal 1, queries["basket_content_products"].size, queries["basket_content_products"].join("\n")
    assert_empty queries["basket_contents_depots"], queries["basket_contents_depots"].join("\n")
    assert_not queries["depots"].any? { |sql| sql.match?(/\bIN\s*\(/i) }, queries["depots"].join("\n")
    assert_operator queries["depots"].size, :<, past_baskets
  end

  test "past zero-quantity basket does not show contents" do
    travel_to "2024-04-08"
    org(
      features: Current.org.features | [ :basket_content ],
      basket_content_member_visible: true,
      basket_content_member_visible_hours_before: 12)
    basket = baskets(:jane_1)
    basket.update_columns(quantity: 0)
    create_basket_content(
      delivery: basket.delivery,
      product: basket_content_products(:carrots),
      basket_size_ids_quantities: { large_id => 1000 },
      depots: Depot.all,
      unit: "kg")
    login(members(:jane))

    get members_deliveries_path

    assert_response :success
    assert_select "#past_deliveries #basket_#{basket.id}"
    assert_select "#past_deliveries details.basket-contents-details", count: 0
  end

  test "default deliveries page only loads contents for visible past baskets" do
    travel_to "2024-06-07"
    org(
      features: Current.org.features | [ :basket_content ],
      basket_content_member_visible: true,
      basket_content_member_visible_hours_before: 12)
    create_basket_content(
      delivery: deliveries(:thursday_9),
      product: basket_content_products(:carrots),
      basket_size_ids_quantities: { large_id => 1000 },
      depots: Depot.all,
      unit: "kg")
    create_basket_content(
      delivery: deliveries(:thursday_1),
      product: basket_content_products(:cucumbers),
      basket_size_ids_quantities: { large_id => 3 },
      depots: Depot.all,
      unit: "pc")
    login(members(:jane))

    instantiated = Hash.new(0)
    callback = ->(*, payload) { instantiated[payload[:class_name]] += payload[:record_count] }
    ActiveSupport::Notifications.subscribed(callback, "instantiation.active_record") {
      get members_deliveries_path
    }

    assert_response :success
    assert_select "#past_deliveries .basket", count: 4
    assert_select "#past_deliveries details.basket-contents-details", count: 1
    assert_equal 1, instantiated["BasketContent"]

    get members_deliveries_path(all_past_deliveries: true)

    assert_response :success
    assert_select "#past_deliveries details.basket-contents-details", count: 2
  end

  test "basket shifts enabled does not N+1 memberships or basket shifts" do
    travel_to "2024-05-17"
    org(
      features: Current.org.features | [ :absence ],
      absences_billed: true,
      basket_shifts_annually: 3)
    login(members(:jane))

    queries = capture_selects {
      get members_deliveries_path(all_past_deliveries: true, all_future_deliveries: true)
    }

    assert_response :success
    total_baskets = css_select(".basket").size
    assert_operator total_baskets, :>=, 10
    assert_operator queries["memberships"].size, :<, total_baskets
    assert_operator queries["basket_shifts"].count { |sql| sql.match?(/\bCOUNT\s*\(/i) }, :<=, 1, queries["basket_shifts"].join("\n")
    assert_operator queries["basket_shifts"].count { |sql| sql.match?(/\bLIMIT\s+/i) }, :<=, 1, queries["basket_shifts"].join("\n")
    assert_operator queries["basket_shifts"].size, :<, total_baskets
  end

  test "redirects when member has no baskets" do
    login(members(:mary))

    get members_deliveries_path

    assert_redirected_to members_login_path
  end

  test "shows next delivery with depot note and handles past-only deliveries" do
    travel_to "2024-04-01"
    member = members(:jane)
    basket = member.current_membership.baskets.first
    basket.depot.update!(public_note: "Bakery front door code is 1234")
    login(member)

    get members_deliveries_path

    assert_response :success
    assert_select "#basket_#{basket.id}", /Large basket/
    assert_select "#basket_#{basket.id}", /Bread/
    assert_select "#basket_#{basket.id}", /Bakery/
    assert_select ".depot-note-body", /Bakery front door code is 1234/

    travel_to "2024-07-01"
    get members_deliveries_path
    assert_response :success
    assert_select "#future_deliveries .nocontent", text: I18n.t("members.deliveries.index.no_future_deliveries")
    assert_select "#past_deliveries .basket"

    travel_to "2025-01-01"
    Current.reset
    get members_deliveries_path
    assert_response :success
    assert_select "#future_deliveries .nocontent", text: I18n.t("members.deliveries.index.no_future_deliveries")
    assert_select "#past_deliveries .basket"
  end

  test "hides basket contents when feature disabled, visibility off, or outside window" do
    travel_to "2024-04-03 13:00"
    create_contents_for_thursday_1
    login(members(:jane))

    get members_deliveries_path
    assert_response :success
    assert_no_match "Carrots", response.body

    travel_to "2024-04-01 12:00"
    enable_basket_content_visibility
    get members_deliveries_path
    assert_response :success
    assert_no_match "Your basket contents", response.body
    assert_no_match "Carrots", response.body

    org(features: Current.org.features | [ :basket_content ], basket_content_member_visible: false)
    travel_to "2024-04-03 13:00"
    get members_deliveries_path
    assert_response :success
    assert_no_match "Your basket contents", response.body
    assert_no_match "Carrots", response.body

    travel_to "2024-04-05"
    get members_deliveries_path
    assert_response :success
    assert_select "#this_week_deliveries", /#{Regexp.escape(delivery_title(deliveries(:thursday_1)))}/
    assert_no_match "Your basket contents", response.body
    assert_no_match "Carrots", response.body

    travel_to "2024-04-08"
    get members_deliveries_path
    assert_response :success
    assert_select "#past_deliveries", /#{Regexp.escape(delivery_title(deliveries(:thursday_1)))}/
    assert_select "details.basket-contents-details", count: 0
    assert_no_match "Carrots", response.body
  end

  test "displays next basket contents with quantity, product URL, title, and note options" do
    travel_to "2024-04-03 13:00"
    create_contents_for_thursday_1
    basket_content_products(:carrots).update!(url: "https://example.com/carrots")
    login(members(:jane))

    enable_basket_content_visibility(
      basket_content_member_display_quantity: true,
      basket_content_member_display_product_url: true,
      basket_content_member_titles: { "en" => "What's in your basket" },
      basket_content_member_notes: { "en" => "No guarantee, last-minute changes are possible" })
    get members_deliveries_path

    assert_response :success
    assert_select "h3", text: "What's in your basket"
    assert_select ".basket-contents-item", text: /Carrots\s+\(1\.0\u202Fkg\)/
    assert_select ".basket-contents-item", text: /Cucumbers\s+\(3\u202Fpc\)/
    assert_select "a[href='https://example.com/carrots']", text: "Carrots"
    assert_select "a", text: "Cucumbers", count: 0
    assert_select ".basket-contents-note", text: /No guarantee, last-minute changes are possible/

    enable_basket_content_visibility(
      basket_content_member_display_quantity: false,
      basket_content_member_display_product_url: false,
      basket_content_member_notes: { "en" => "" })
    get members_deliveries_path

    assert_response :success
    assert_select ".basket-contents-item", text: /Carrots/
    assert_select ".basket-contents-item", text: /Cucumbers/
    contents_text = css_select(".basket-contents").text
    assert_not_includes contents_text, "kg"
    assert_not_includes contents_text, "pc"
    assert_select "a[href='https://example.com/carrots']", count: 0
    assert_select ".basket-contents-note", count: 0
  end

  test "places today, this week, and past deliveries in their respective sections" do
    travel_to "2024-04-04 13:00"
    enable_basket_content_visibility
    org(basket_content_member_notes: { "en" => "No guarantee, last-minute changes are possible" })
    create_contents_for_thursday_1
    create_basket_content(
      delivery: deliveries(:thursday_2),
      product: basket_content_products(:carrots),
      basket_size_ids_quantities: { large_id => 1000 },
      depots: Depot.all,
      unit: "kg")
    login(members(:jane))
    basket = baskets(:jane_1)
    title = delivery_title(deliveries(:thursday_1))

    get members_deliveries_path
    assert_response :success
    assert_select "h2", text: "Today"
    assert_select "#this_week_deliveries", count: 0
    assert_select "h3", text: "Your basket contents"
    assert_select "details.basket-contents-details", count: 0
    assert_select "#past_deliveries #basket_#{basket.id}", count: 0

    travel_to "2024-04-05"
    get members_deliveries_path
    assert_response :success
    assert_select "h2", text: "This week"
    assert_select "h2", text: "Next"
    assert_select "h2", text: "Today", count: 0
    assert_select "#this_week_deliveries" do
      assert_select ".basket-title", text: title
      assert_select ".basket-contents-item", count: 2
      assert_select "details", count: 0
    end
    assert_select "#this_week_deliveries > .basket-contents-note", count: 1
    assert_select "#past_deliveries .basket-title", text: title, count: 0

    travel_to "2024-04-16"
    get members_deliveries_path
    assert_response :success
    assert_select "#this_week_deliveries", count: 0
    assert_select "#past_deliveries details.basket-contents-details:not([open])", count: 2
    assert_select "#past_deliveries details .basket-contents-note", count: 2
    assert_select "#past_deliveries > .basket-contents-note", count: 0
  end

  test "all_past_deliveries shows previous membership baskets within 12 months and hides absent contents" do
    travel_to "2024-04-16"
    enable_basket_content_visibility
    create_basket_content(
      delivery: deliveries(:monday_past_3),
      product: basket_content_products(:carrots),
      basket_size_ids_quantities: { medium_id => 1000 },
      depots: Depot.all,
      unit: "kg")
    login(members(:john))

    get members_deliveries_path
    assert_response :success
    assert_select "#past_deliveries", /#{Regexp.escape(delivery_title(deliveries(:monday_1)))}/
    assert_no_match "Carrots", response.body

    get members_deliveries_path(all_past_deliveries: true)
    assert_response :success
    assert_select "#past_deliveries" do
      assert_select ".basket-title", text: delivery_title(deliveries(:monday_past_3))
      assert_select "details.basket-contents-details:not([open])", text: /Carrots/
      assert_select ".basket-title", text: delivery_title(deliveries(:monday_past_1)), count: 0
      assert_select ".basket-title", text: delivery_title(deliveries(:monday_past_2)), count: 0
    end

    delete members_logout_path
    travel_to "2024-05-03"
    create_basket_content(
      delivery: deliveries(:thursday_5),
      product: basket_content_products(:carrots),
      basket_size_ids_quantities: { large_id => 1000 },
      depots: Depot.all,
      unit: "kg")
    login(members(:jane))

    get members_deliveries_path
    assert_response :success
    assert_select "#this_week_deliveries" do
      assert_select ".basket-title", text: delivery_title(deliveries(:thursday_5))
      assert_select ".basket-contents-item", count: 0
      assert_select "details", count: 0
    end
  end

  test "index renders calendar subscribe link beside h1 inside page-heading" do
    travel_to "2024-01-01"
    login(members(:john))

    get members_deliveries_path
    assert_response :success
    assert_select ".page-heading > h1", text: "Deliveries"
    assert_select ".page-heading > a.calendar-btn"
    assert_select "h1 a.calendar-btn", count: 0
  end

  private

  def enable_basket_content_visibility(columns = {})
    org({
      features: Current.org.features | [ :basket_content ],
      basket_content_member_visible: true,
      basket_content_member_visible_hours_before: 12,
      basket_content_member_display_quantity: true
    }.merge(columns))
  end

  def create_contents_for_thursday_1
    create_basket_content(
      delivery: deliveries(:thursday_1),
      product: basket_content_products(:carrots),
      basket_size_ids_quantities: { large_id => 1000 },
      depots: Depot.all,
      unit: "kg")
    create_basket_content(
      delivery: deliveries(:thursday_1),
      product: basket_content_products(:cucumbers),
      basket_size_ids_quantities: { large_id => 3 },
      depots: Depot.all,
      unit: "pc")
  end

  def delivery_title(delivery)
    I18n.l(delivery.date, format: :long_no_year).titleize
  end

  def capture_selects
    queries = Hash.new { |hash, key| hash[key] = [] }
    callback = ->(*, payload) {
      sql = payload[:sql].to_s
      next if payload[:name] == "SCHEMA" || !sql.match?(/\ASELECT/i)

      table = sql[/FROM\s+["`]?(basket_contents_depots|basket_content_products|basket_contents|basket_shifts|depots|memberships)["`]?/i, 1]
      queries[table.downcase] << sql if table
    }
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") { yield }
    queries
  end
end
