# frozen_string_literal: true

require "test_helper"

class DeliveriesControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "admin.acme.test"
    travel_to "2024-09-11"
    login admins(:super)
  end

  def login(admin)
    session = Session.create!(
      admin_email: admin.email,
      remote_addr: "127.0.0.1",
      user_agent: "Test Browser")
    get "/sessions/#{session.generate_token_for(:redeem)}"
  end

  test "new form selects bulk dates and disables unique date server-side" do
    get new_delivery_path

    assert_response :success
    assert_select "a[aria-controls=bulk_dates][aria-selected=true]"
    assert_select "fieldset#bulk_dates:not([disabled])"
    assert_select "fieldset#unique_date[disabled]"
    assert_select "input#delivery_bulk_dates_starts_on[required]"
    assert_select "input#delivery_date[required]"
    assert_select ".admin-info-pane", text: /not always the calendar year/
    assert_select ".admin-info-pane a[href='/handbook/deliveries#fiscal-year']"
    assert_select "#unique_date .delivery-fiscal-year"
    assert_select ".admin-warning-pane", text: /already started/, count: 0
    assert_select "button[type=submit][data-confirm]", count: 0
  end

  test "new delivery form shows the fiscal year of the entered date" do
    post deliveries_path, params: {
      delivery: {
        date: "2025-06-02",
        basket_size_price_percentage: -1
      }
    }

    assert_response :unprocessable_entity
    assert_select ".delivery-fiscal-year", text: I18n.t(
      "active_admin.resources.delivery.fiscal_year_of_date", year: "2025")
    assert_select "button[type=submit][data-confirm]", count: 0
  end

  test "fiscal year preview returns the fiscal year of a date" do
    get fiscal_year_deliveries_path(date: "2025-06-02")

    assert_response :success
    assert_select ".delivery-fiscal-year", text: I18n.t(
      "active_admin.resources.delivery.fiscal_year_of_date", year: "2025")
    assert_select ".delivery-fiscal-year[data-confirm=''][data-for-date='2025-06-02']"
  end

  test "fiscal year preview confirm matches the entered date" do
    date = Date.new(2024, 9, 16)
    count = Delivery.memberships_receiving_basket_count(date)

    get fiscal_year_deliveries_path(date: date.iso8601)

    assert_response :success
    preview = css_select(".delivery-fiscal-year").first
    assert_equal date.iso8601, preview["data-for-date"]
    assert_includes preview["data-confirm"], count.to_s
  end

  test "create confirm for a current fiscal year date includes the membership count" do
    date = Date.new(2024, 9, 16)
    count = Delivery.memberships_receiving_basket_count(date)
    assert count.positive?

    post deliveries_path, params: {
      delivery: {
        date: date.to_s,
        basket_size_price_percentage: -1
      }
    }

    assert_response :unprocessable_entity
    confirm = css_select("button[type=submit]").first["data-confirm"]
    assert_includes confirm, count.to_s
    assert_includes confirm, "weekday"
    assert_not_includes confirm, "special delivery"
  end

  test "bulk create confirm includes memberships that receive at least one basket" do
    delivery = Delivery.new(
      bulk_dates_starts_on: "2024-09-16",
      bulk_dates_ends_on: "2024-09-30",
      bulk_dates_weeks_frequency: 1,
      bulk_dates_wdays: [ 1 ])
    count = Delivery.memberships_receiving_basket_count_for(delivery.bulk_dates)
    assert count.positive?

    post deliveries_path, params: {
      delivery: {
        bulk_dates_starts_on: "2024-09-16",
        bulk_dates_ends_on: "2024-09-30",
        bulk_dates_weeks_frequency: 1,
        bulk_dates_wdays: [ 1 ],
        basket_size_price_percentage: -1
      }
    }

    assert_response :unprocessable_entity
    confirm = css_select("button[type=submit]").first["data-confirm"]
    assert_includes confirm, "at least one"
    assert_includes confirm, count.to_s
  end

  test "creates a unique date even when leftover bulk dates are submitted" do
    assert_difference -> { Delivery.count }, 1 do
      post deliveries_path, params: {
        delivery: {
          date: "2024-09-18",
          bulk_dates_starts_on: "2024-09-11",
          bulk_dates_wdays: [ 1 ]
        }
      }
    end

    delivery = Delivery.find_by!(date: "2024-09-18")
    assert_redirected_to delivery_path(delivery)
    assert_nil delivery.bulk_dates_starts_on
  end

  test "keeps unique date selected after another field is invalid" do
    assert_no_difference -> { Delivery.count } do
      post deliveries_path, params: {
        delivery: {
          date: "2024-09-18",
          bulk_dates_starts_on: "2024-09-11",
          basket_size_price_percentage: -1
        }
      }
    end

    assert_response :unprocessable_entity
    assert_select "a[aria-controls=unique_date][aria-selected=true]"
    assert_select "fieldset#unique_date:not([disabled])"
    assert_select "fieldset#bulk_dates[disabled]"
    assert_select "input#delivery_date[value='2024-09-18']"
  end

  test "absences link uses basket quantities" do
    travel_to "2024-04-01"
    baskets(:anna_1).update_columns(state: "absent", quantity: 2)

    get delivery_path(deliveries(:monday_1))

    assert_response :success
    assert_select ".delivery-footer a", text: "2 absences"
    assert_select ".delivery-totals", text: /Total\s/
    assert_select ".delivery-totals sup", count: 0
    assert_select ".delivery-footer .is-italic", count: 0
  end

  test "delivery totals include absent quantities when the setting is on" do
    travel_to "2024-04-01"
    Current.org.update!(delivery_basket_counts_include_absences: true)
    baskets(:anna_1).update_columns(state: "absent", quantity: 2)

    get delivery_path(deliveries(:monday_1))

    assert_response :success
    assert_select ".delivery-footer a", text: "2 absences"
    assert_select ".delivery-totals sup.delivery-total-mark", text: "*"
    assert_select ".dashboard-section th sup.delivery-total-mark", text: "*"
    assert_select ".delivery-footer.cluster.is-spread .is-italic", text: I18n.t("delivery.absences_included_mark")
  end

  test "show depot rows include a sortable grip" do
    travel_to "2024-04-01"
    login admins(:super)

    get delivery_path(deliveries(:monday_1))

    assert_response :success
    assert_select "tbody[data-controller='sortable'] .cluster.is-nowrap > .sortable-handle"
  end

  test "index CSV includes a count column per basket size next to baskets" do
    travel_to "2024-04-01"

    get deliveries_path(format: :csv, scope: :all, q: { during_year: 2024 })

    assert_response :success
    csv = CSV.parse(response.body.delete_prefix("\uFEFF"), headers: true)
    baskets_header = Delivery.human_attribute_name(:baskets)
    small, medium, large = basket_sizes(:small, :medium, :large)
    id_header = Delivery.human_attribute_name(:id)
    baskets_index = csv.headers.index(baskets_header)

    assert_equal [ small.name, medium.name, large.name ], csv.headers[baskets_index + 1, 3]

    monday = csv.find { |row| row[id_header] == deliveries(:monday_1).id.to_s }
    assert_equal "3", monday[baskets_header]
    assert_equal "1", monday[small.name]
    assert_equal "1", monday[medium.name]
    assert_equal "1", monday[large.name]

    thursday = csv.find { |row| row[id_header] == deliveries(:thursday_1).id.to_s }
    assert_equal "1", thursday[baskets_header]
    assert_equal "0", thursday[small.name]
    assert_equal "0", thursday[medium.name]
    assert_equal "1", thursday[large.name]
  end

  test "index CSV basket size columns come from the exported deliveries" do
    travel_to "2024-04-01"

    get deliveries_path(format: :csv, scope: :all, q: {
      during_year: 2024,
      date_eq: deliveries(:thursday_1).date
    })

    assert_response :success
    csv = CSV.parse(response.body.delete_prefix("\uFEFF"), headers: true)
    small, medium, large = basket_sizes(:small, :medium, :large)

    assert_includes csv.headers, large.name
    assert_not_includes csv.headers, small.name
    assert_not_includes csv.headers, medium.name
  end

  test "index shows short localized week column and filters by cweek" do
    travel_to "2024-01-01"

    get deliveries_path(scope: :all, q: { during_year: 2024, cweek: 14 })

    assert_response :success
    assert_select "label[for='q_cweek']", text: Delivery.human_attribute_name(:cweek)
    headers = css_select("table.data-table thead th").map { |th| th.text.strip }
    assert_equal [ "#", "W" ], headers.first(2)
    assert_select "span.delivery-meta", text: "W14"
    assert_select "span.delivery-meta", text: "#1"
    assert_select "tr#delivery_#{deliveries(:monday_1).id}"
    assert_select "tr#delivery_#{deliveries(:monday_2).id}", count: 0
  end

  test "show page title includes week label and delivery number with shared meta style" do
    delivery = deliveries(:monday_1)

    get delivery_path(delivery)

    assert_response :success
    assert_select "h2.admin-page-title span.delivery-meta", text: "W14"
    assert_select "h2.admin-page-title span.delivery-meta", text: "#1"
  end

  test "index CSV appends a count column per basket complement at the end" do
    travel_to "2024-04-01"
    bread, cheese, eggs = basket_complements(:bread, :cheese, :eggs)
    deliveries(:monday_1).basket_complements << cheese
    baskets(:anna_1).update!(
      baskets_basket_complements_attributes: {
        "0" => { basket_complement_id: cheese.id, quantity: 3 }
      })
    baskets(:jane_1).update!(
      baskets_basket_complements_attributes: {
        "0" => { basket_complement_id: eggs.id, quantity: 2 }
      })

    get deliveries_path(format: :csv, scope: :all, q: { during_year: 2024 })

    assert_response :success
    csv = CSV.parse(response.body.delete_prefix("\uFEFF"), headers: true)
    id_header = Delivery.human_attribute_name(:id)
    note_header = Delivery.human_attribute_name(:note)
    note_index = csv.headers.index(note_header)

    assert_equal [ bread.name, cheese.name, eggs.name ], csv.headers[(note_index + 1)..]

    monday = csv.find { |row| row[id_header] == deliveries(:monday_1).id.to_s }
    assert_equal "1", monday[bread.name]
    assert_equal "3", monday[cheese.name]
    assert_equal "0", monday[eggs.name]

    thursday = csv.find { |row| row[id_header] == deliveries(:thursday_1).id.to_s }
    assert_equal "1", thursday[bread.name]
    assert_equal "0", thursday[cheese.name]
    assert_equal "2", thursday[eggs.name]
  end

  test "index CSV keeps complement names that would otherwise be humanized" do
    travel_to "2024-04-01"
    bread = basket_complements(:bread)
    bread.update!(names: { "en" => "Brot D" })

    get deliveries_path(format: :csv, scope: :all, q: { during_year: 2024 })

    assert_response :success
    csv = CSV.parse(response.body.delete_prefix("\uFEFF"), headers: true)
    note_index = csv.headers.index(Delivery.human_attribute_name(:note))

    assert_includes csv.headers[(note_index + 1)..], "Brot D"
    assert_not_includes csv.headers, "Brot d"
  end

  test "index CSV date range filter includes FY-used complements as 0 and omits complements unused in that FY" do
    travel_to "2024-04-01"
    bread, cheese, eggs = basket_complements(:bread, :cheese, :eggs)
    deliveries(:thursday_2).basket_complements << cheese
    baskets(:jane_2).update!(
      baskets_basket_complements_attributes: {
        "0" => { basket_complement_id: cheese.id, quantity: 4 }
      })
    BasketsBasketComplement.new(
      basket: baskets(:john_past_1),
      basket_complement: eggs,
      quantity: 2,
      price: eggs.price).save!(validate: false)

    get deliveries_path(format: :csv, scope: :all, q: {
      date_gteq: "2024-04-01",
      date_lteq: "2024-04-07"
    })

    assert_response :success
    csv = CSV.parse(response.body.delete_prefix("\uFEFF"), headers: true)
    note_index = csv.headers.index(Delivery.human_attribute_name(:note))

    assert_equal 2, csv.size
    assert_equal [ bread.name, cheese.name ], csv.headers[(note_index + 1)..]
    assert_equal 2, csv.sum { |row| row[bread.name].to_i }
    assert_equal 0, csv.sum { |row| row[cheese.name].to_i }
    assert_not_includes csv.headers, eggs.name
  end

  test "index CSV spanning two fiscal years includes complements used in either FY" do
    travel_to "2024-04-01"
    bread, cheese, eggs = basket_complements(:bread, :cheese, :eggs)
    deliveries(:thursday_2).basket_complements << cheese
    baskets(:jane_2).update!(
      baskets_basket_complements_attributes: {
        "0" => { basket_complement_id: cheese.id, quantity: 4 }
      })
    BasketsBasketComplement.new(
      basket: baskets(:john_past_1),
      basket_complement: eggs,
      quantity: 2,
      price: eggs.price).save!(validate: false)

    get deliveries_path(format: :csv, scope: :all, q: {
      date_gteq: "2023-04-01",
      date_lteq: "2024-04-07"
    })

    assert_response :success
    csv = CSV.parse(response.body.delete_prefix("\uFEFF"), headers: true)
    note_index = csv.headers.index(Delivery.human_attribute_name(:note))

    assert_equal [ bread.name, cheese.name, eggs.name ], csv.headers[(note_index + 1)..]
  end

  test "index CSV basket_complements names column only includes complements used on that delivery" do
    travel_to "2024-04-01"
    bread = basket_complements(:bread)
    id_header = Delivery.human_attribute_name(:id)
    complements_header = Delivery.human_attribute_name(:basket_complements)

    get deliveries_path(format: :csv, scope: :all, q: {
      date_gteq: "2024-04-01",
      date_lteq: "2024-04-14"
    })

    assert_response :success
    csv = CSV.parse(response.body.delete_prefix("\uFEFF"), headers: true)

    monday_1 = csv.find { |row| row[id_header] == deliveries(:monday_1).id.to_s }
    thursday_1 = csv.find { |row| row[id_header] == deliveries(:thursday_1).id.to_s }
    monday_2 = csv.find { |row| row[id_header] == deliveries(:monday_2).id.to_s }

    assert_equal bread.name, monday_1[complements_header]
    assert_equal bread.name, thursday_1[complements_header]
    assert_equal "", monday_2[complements_header]
  end

  test "index CSV adds no complement columns when the organization has no complements" do
    travel_to "2024-04-01"
    Shop::ProductVariant.update_all(basket_complement_id: nil)
    BasketsBasketComplement.delete_all
    MembershipsBasketComplement.delete_all
    MembersBasketComplement.delete_all
    BasketComplement.delete_all

    get deliveries_path(format: :csv, scope: :all, q: { during_year: 2024 })

    assert_response :success
    csv = CSV.parse(response.body.delete_prefix("\uFEFF"), headers: true)

    assert_equal Delivery.human_attribute_name(:note), csv.headers.last
    assert_not_includes csv.headers, Delivery.human_attribute_name(:basket_complements)
  end

  test "index CSV complement counts respect delivery_basket_counts_include_absences" do
    travel_to "2024-04-01"
    bread = basket_complements(:bread)
    id_header = Delivery.human_attribute_name(:id)
    baskets(:jane_1).update_column(:state, "absent")

    get deliveries_path(format: :csv, scope: :all, q: {
      date_gteq: "2024-04-01",
      date_lteq: "2024-04-07"
    })

    assert_response :success
    csv = CSV.parse(response.body.delete_prefix("\uFEFF"), headers: true)
    thursday = csv.find { |row| row[id_header] == deliveries(:thursday_1).id.to_s }
    assert_equal "0", thursday[bread.name]

    Current.org.update!(delivery_basket_counts_include_absences: true)

    get deliveries_path(format: :csv, scope: :all, q: {
      date_gteq: "2024-04-01",
      date_lteq: "2024-04-07"
    })

    assert_response :success
    csv = CSV.parse(response.body.delete_prefix("\uFEFF"), headers: true)
    thursday = csv.find { |row| row[id_header] == deliveries(:thursday_1).id.to_s }
    assert_equal "1", thursday[bread.name]
  end
end
