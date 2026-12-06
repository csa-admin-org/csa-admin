# frozen_string_literal: true

require "test_helper"

class DashboardTest < ActionDispatch::IntegrationTest
  setup do
    host! "admin.acme.test"
  end

  def login(admin)
    session = Session.create!(
      admin_email: admin.email,
      remote_addr: "127.0.0.1",
      user_agent: "Test Browser")
    get "/sessions/#{session.generate_token_for(:redeem)}"
  end

  test "renders the two-week calendar with busy days" do
    travel_to "2024-04-01"
    login admins(:super)

    get root_path

    assert_response :success
    assert_select ".calendar"
    assert_select ".calendar-day", count: 14
    assert_select ".calendar-day.is-today", count: 1
    assert_select ".calendar-day.is-event", count: 5
    assert_select ".calendar-day.is-event a.calendar-date", text: "1"
    assert_select ".calendar-day.is-event a.calendar-date", text: "4"
    assert_select ".calendar-day.is-event a.calendar-date", text: "5"
    assert_select ".calendar-day.is-event a.calendar-date", text: "8"
    assert_select ".calendar-day.is-event a.calendar-date", text: "11"
    assert_select ".calendar-count svg", minimum: 1
    assert_select ".calendar-count", text: "–", count: 0
    assert_select ".calendar-day.is-delivery a.calendar-date", minimum: 1
    assert_select "turbo-frame#dashboard_calendar[target='_top']"
    assert_select ".calendar-nav"
    assert_select ".calendar-nav-control.is-disabled", count: 1
    assert_select ".calendar-nav-control[href='/?week=2024-W13'][data-turbo-frame='dashboard_calendar'][data-turbo-action='advance']"
    assert_select ".calendar-nav-control[href='/?week=2024-W15'][data-turbo-frame='dashboard_calendar'][data-turbo-action='advance']"
    assert_select ".calendar-day:first-child .calendar-cweek", count: 0
    assert_select ".calendar-week-group:nth-child(2) .calendar-day:last-child button.calendar-cweek.delivery-meta[type='button'][aria-expanded='false'][aria-controls='calendar-recap-2024-04-01'][title='#{Delivery.human_attribute_name(:cweek)}']", text: "W14"
    assert_select ".calendar-week-group:nth-child(3) .calendar-day:last-child button.calendar-cweek.delivery-meta[type='button'][aria-expanded='false'][aria-controls='calendar-recap-2024-04-08'][title='#{Delivery.human_attribute_name(:cweek)}']", text: "W15"
    assert_select ".calendar-nav-range", text: "1 Apr–14 Apr"
  end

  test "pages the calendar by week" do
    travel_to "2024-04-01"
    login admins(:super)

    get root_path(week: "2024-W15")

    assert_response :success
    assert_select "turbo-frame#dashboard_calendar"
    assert_select ".calendar-day", count: 14
    assert_select ".calendar-day.is-today", count: 0
    assert_select ".calendar-day.is-event a.calendar-date", text: "8"
    assert_select ".calendar-day.is-event a.calendar-date", text: "11"
    assert_select ".calendar-day.is-event a.calendar-date", text: "15"
    assert_select ".calendar-nav-control[href='/'][data-turbo-frame='dashboard_calendar'][data-turbo-action='advance']"
    assert_select ".calendar-nav-control.is-disabled", count: 0
    assert_select ".calendar-nav-control[href='/?week=2024-W14'][data-turbo-frame='dashboard_calendar']"
    assert_select ".calendar-nav-control[href='/?week=2024-W16'][data-turbo-frame='dashboard_calendar']"
  end

  test "clamps a far-future week to the last busy Monday" do
    travel_to "2024-04-01"
    login admins(:super)

    get root_path(week: "2099-W01")

    assert_response :success
    assert_select ".calendar-day a.calendar-date", text: "9"
    assert_select ".calendar-nav-control.is-disabled", count: 1
    assert_select ".calendar-nav-control[href='/?week=2025-W23']"
  end

  test "ignores an invalid week param" do
    travel_to "2024-04-01"
    login admins(:super)

    get root_path(week: "nope")

    assert_response :success
    assert_select ".calendar-day.is-today", count: 1
    assert_select ".calendar-nav-control.is-disabled", count: 1
  end

  test "hides the calendar when the default fortnight is empty" do
    travel_to "2024-08-01"
    login admins(:super)

    get root_path

    assert_response :success
    assert_select ".calendar", count: 0
    assert_select "turbo-frame#dashboard_calendar.is-hidden", count: 1
    assert_select "turbo-frame#dashboard_calendar .panel", count: 0
  end

  test "keeps a paged empty fortnight visible" do
    travel_to "2024-08-01"
    login admins(:super)

    get root_path(week: "2024-W32")

    assert_response :success
    assert_select "turbo-frame#dashboard_calendar"
    assert_select ".calendar-day", count: 14
    assert_select ".calendar-nav-control[href='/']"
  end

  test "links activity days through the activity date filter" do
    travel_to "2024-04-01"
    activity = create_activity(date: Date.new(2024, 4, 2))
    ActivityParticipation.create!(member: members(:martha), activity: activity, participants_count: 1)
    login admins(:super)

    get root_path

    assert_response :success
    assert_select ".calendar-count[href*='activity_date_gteq']"
    assert_select ".calendar-count[href*='activity_id_in']", count: 0
  end

  test "mutes past days and keeps their counts" do
    travel_to "2024-04-04"
    login admins(:super)

    get root_path

    assert_response :success
    assert_select ".calendar-day.is-past", minimum: 3
    assert_select ".calendar-day.is-past.is-delivery a.calendar-date", text: "1"
    assert_select ".calendar-day.is-past .calendar-count", minimum: 1
    assert_select ".calendar-day.is-today.is-event a.calendar-date", text: "4"
  end

  test "hides shop counters when the shop feature is off" do
    travel_to "2024-04-01"
    org(features: Current.org.features - [ :shop ])
    login admins(:super)

    get root_path

    assert_response :success
    assert_select ".calendar-day.is-event", count: 4
    assert_select ".calendar-count[title='#{I18n.t("shop.title")}']", count: 0
  end

  test "hides activity counters when the activity feature is off" do
    travel_to "2024-04-01"
    create_activity(date: Date.new(2024, 4, 2))
    org(features: Current.org.features - [ :activity ])
    login admins(:super)

    get root_path

    assert_response :success
    assert_select ".calendar"
    assert_select ".calendar-count[title='#{I18n.t("activities.halfday_work.other")}']", count: 0
  end

  test "next delivery marks totals that include absences" do
    travel_to "2024-04-01"
    Current.org.update!(delivery_basket_counts_include_absences: true)
    baskets(:anna_1).update_columns(state: "absent", quantity: 2)
    login admins(:super)

    get root_path

    assert_response :success
    assert_select ".delivery-totals sup.delivery-total-mark", text: "*"
    assert_select ".delivery-totals .is-muted", count: 0
    assert_select ".delivery-footer.cluster.is-spread .is-italic", text: I18n.t("delivery.absences_included_mark")
    assert_select ".delivery-footer a", text: "2 absences"
  end

  test "next delivery depot rows show a sortable grip" do
    travel_to "2024-04-01"
    login admins(:super)

    get root_path

    assert_response :success
    assert_select "tbody[data-controller='sortable'] .cluster.is-nowrap > .sortable-handle"
  end

  test "next delivery panel title drops prefix and shows weekday, date, week, and number" do
    travel_to "2024-04-01"
    login admins(:super)

    get root_path

    assert_response :success
    assert_select ".panel-title a[href='#{delivery_path(deliveries(:monday_1))}']" do |links|
      text = links.first.text.squish
      assert_equal "Monday 1 April W14 #1", text
    end
    assert_select ".panel-title", text: /Delivery on/, count: 0
    assert_select ".panel-title span.delivery-meta", text: "W14"
    assert_select ".panel-title span.delivery-meta", text: "#1"
  end

  test "calendar shows collapsed per-week recap under each multi-delivery week with zoom toggle after title" do
    travel_to "2024-04-01"
    small, medium, large = basket_sizes(:small, :medium, :large)
    bread, eggs = basket_complements(:bread, :eggs)
    baskets(:jane_1).update!(
      baskets_basket_complements_attributes: {
        "0" => { basket_complement_id: eggs.id, quantity: 3 }
      })
    login admins(:super)

    get root_path

    assert_response :success
    assert_select "turbo-frame#dashboard_calendar .panel[data-controller='calendar-details']"
    assert_select ".calendar details", count: 0
    assert_select ".calendar-recap-actions", count: 0
    assert_select ".calendar-recap-toggle", count: 0
    assert_select ".calendar-recap-heading", count: 0
    assert_select ".calendar-week-group", count: 2

    label = I18n.t("active_admin.details")
    assert_select "turbo-frame#dashboard_calendar .panel-actions .calendar-details-toggle", count: 0
    assert_select "turbo-frame#dashboard_calendar .panel-title-heading h3 + button.calendar-details-toggle[type='button'][aria-expanded='false'][aria-controls='calendar-recap-2024-04-01 calendar-recap-2024-04-08'][aria-label='#{label}'][title='#{label}'][data-calendar-details-target='button'][data-action='calendar-details#toggle']" do
      assert_select "span[data-calendar-details-target='expandIcon']:not(.is-hidden) svg", count: 1
      assert_select "span.is-hidden[data-calendar-details-target='collapseIcon'] svg", count: 1
    end

    assert_select ".calendar-week-group:nth-child(2) .calendar-week + .calendar-recap#calendar-recap-2024-04-01.is-hidden[data-calendar-details-target='panel']"
    assert_select "#calendar-recap-2024-04-01 .calendar-recap-table:nth-of-type(1) thead th:nth-child(2)", text: "4"
    assert_select "#calendar-recap-2024-04-01 .calendar-recap-table:nth-of-type(1) tbody tr:nth-child(1) td.col-name", text: small.name
    assert_select "#calendar-recap-2024-04-01 .calendar-recap-table:nth-of-type(1) tbody tr:nth-child(1) td:nth-child(2)", text: "1"
    assert_select "#calendar-recap-2024-04-01 .calendar-recap-table:nth-of-type(1) tbody tr:nth-child(2) td.col-name", text: medium.name
    assert_select "#calendar-recap-2024-04-01 .calendar-recap-table:nth-of-type(1) tbody tr:nth-child(3) td.col-name", text: large.name
    assert_select "#calendar-recap-2024-04-01 .calendar-recap-table:nth-of-type(1) tbody tr:nth-child(3) td:nth-child(2)", text: "2"
    assert_select "#calendar-recap-2024-04-01 .calendar-recap-table:nth-of-type(2) tbody tr:nth-child(1) td.col-name", text: bread.name
    assert_select "#calendar-recap-2024-04-01 .calendar-recap-table:nth-of-type(2) tbody tr:nth-child(1) td:nth-child(2)", text: "2"
    assert_select "#calendar-recap-2024-04-01 .calendar-recap-table:nth-of-type(2) tbody tr:nth-child(2) td.col-name", text: eggs.name
    assert_select "#calendar-recap-2024-04-01 .calendar-recap-table:nth-of-type(2) tbody tr:nth-child(2) td:nth-child(2)", text: "3"

    assert_select ".calendar-week-group:nth-child(2) .calendar-weekdays", count: 0
    assert_select ".calendar-week-group:nth-child(3) .calendar-weekdays.is-hidden[aria-hidden='true'][data-calendar-details-target='weekdays'][data-calendar-details-for='calendar-recap-2024-04-01'] .calendar-weekday", count: 7
    assert_select ".calendar-week-group:nth-child(3) .calendar-week + .calendar-recap#calendar-recap-2024-04-08.is-hidden[data-calendar-details-target='panel']"
    assert_select "#calendar-recap-2024-04-08 .calendar-recap-table:nth-of-type(1) thead th:nth-child(2)", text: "2"
    assert_select "#calendar-recap-2024-04-08 .calendar-recap-table:nth-of-type(2) tbody tr", count: 1
    assert_select "#calendar-recap-2024-04-08 .calendar-recap-table:nth-of-type(2) tbody tr:nth-child(1) td.col-name", text: bread.name
    assert_select "#calendar-recap-2024-04-08 .calendar-recap-table:nth-of-type(2) tbody tr:nth-child(1) td:nth-child(2)", text: "1"
  end

  test "calendar shows recap only under the week with multiple deliveries" do
    travel_to "2024-04-01"
    deliveries(:thursday_2).destroy!
    login admins(:super)

    get root_path

    assert_response :success
    assert_select ".calendar-recap", count: 1
    assert_select ".calendar-week-group:nth-child(2) #calendar-recap-2024-04-01"
    assert_select ".calendar-week-group:nth-child(2) .calendar-day:last-child button.calendar-cweek.delivery-meta[aria-expanded='false'][aria-controls='calendar-recap-2024-04-01'][data-calendar-details-target='weekButton'][data-action='calendar-details#toggleWeek']", text: "W14"
    assert_select ".calendar-week-group:nth-child(3) .calendar-weekdays.is-hidden[data-calendar-details-target='weekdays'][data-calendar-details-for='calendar-recap-2024-04-01']"
    assert_select ".calendar-week-group:nth-child(3) .calendar-day:last-child span.calendar-cweek.delivery-meta", text: "W15"
    assert_select ".calendar-week-group:nth-child(3) button.calendar-cweek", count: 0
    assert_select ".calendar-week-group:nth-child(3) .calendar-recap", count: 0
    assert_select "button.calendar-details-toggle[aria-controls='calendar-recap-2024-04-01']"
  end

  test "calendar omits repeated weekdays when only the second week has details" do
    travel_to "2024-04-01"
    deliveries(:thursday_1).destroy!
    login admins(:super)

    get root_path

    assert_response :success
    assert_select ".calendar-recap", count: 1
    assert_select ".calendar-week-group:nth-child(2) .calendar-day:last-child span.calendar-cweek.delivery-meta", text: "W14"
    assert_select ".calendar-week-group:nth-child(2) button.calendar-cweek", count: 0
    assert_select ".calendar-week-group:nth-child(3) #calendar-recap-2024-04-08"
    assert_select ".calendar-week-group:nth-child(3) .calendar-day:last-child button.calendar-cweek.delivery-meta[aria-controls='calendar-recap-2024-04-08']", text: "W15"
    assert_select ".calendar-week-group:nth-child(3) .calendar-weekdays", count: 0
  end

  test "calendar hides recap and toggle button when each visible week has at most one delivery" do
    travel_to "2024-04-01"
    deliveries(:thursday_1).destroy!
    deliveries(:thursday_2).destroy!
    login admins(:super)

    get root_path

    assert_response :success
    assert_select ".calendar"
    assert_select "turbo-frame#dashboard_calendar .panel[data-controller='calendar-details']", count: 0
    assert_select ".calendar-recap", count: 0
    assert_select ".calendar-details-toggle", count: 0
    assert_select "button.calendar-cweek", count: 0
    assert_select ".calendar-week-group:nth-child(2) .calendar-day:last-child span.calendar-cweek.delivery-meta", text: "W14"
    assert_select ".calendar-week-group:nth-child(3) .calendar-day:last-child span.calendar-cweek.delivery-meta", text: "W15"
  end

  test "calendar recap omits complements table when no complements are ordered" do
    travel_to "2024-04-01"
    Shop::OrderItem.delete_all
    BasketsBasketComplement.delete_all
    login admins(:super)

    get root_path

    assert_response :success
    assert_select ".calendar-recap", count: 2
    assert_select "#calendar-recap-2024-04-01 .calendar-recap-table", count: 1
    assert_select "#calendar-recap-2024-04-01 .calendar-recap-table thead th.col-name", text: Basket.model_name.human(count: 2)
  end

  test "calendar localizes ISO week numbers via delivery.cweek" do
    travel_to "2024-04-01"
    login admins(:super)

    get root_path(locale: "de")

    assert_response :success
    assert_select ".calendar-week-group:nth-child(2) .calendar-cweek[title='#{Delivery.human_attribute_name(:cweek, locale: :de)}']", text: "KW 14"
    assert_select ".calendar-week-group:nth-child(3) .calendar-cweek[title='#{Delivery.human_attribute_name(:cweek, locale: :de)}']", text: "KW 15"

    get root_path(locale: "fr")

    assert_response :success
    assert_select ".calendar-week-group:nth-child(2) .calendar-cweek[title='#{Delivery.human_attribute_name(:cweek, locale: :fr)}']", text: "S14"
    assert_select ".calendar-week-group:nth-child(3) .calendar-cweek[title='#{Delivery.human_attribute_name(:cweek, locale: :fr)}']", text: "S15"
  end

  test "calendar renders week chip below counts when Sunday has a delivery" do
    travel_to "2024-04-01"
    deliveries(:thursday_1).update_columns(date: Date.new(2024, 4, 7))
    login admins(:super)

    get root_path

    assert_response :success
    assert_select ".calendar-week-group:nth-child(2) .calendar-day:last-child.is-delivery" do
      assert_select "a.calendar-date", text: "7"
      assert_select ".calendar-counts + .calendar-cweek-slot button.calendar-cweek.delivery-meta[aria-expanded='false'][aria-controls='calendar-recap-2024-04-01']", text: "W14"
    end
  end

  test "billing panel renders NewMemberFee row, subtotal, and projected total matching payments" do
    travel_to "2024-05-01"
    create_invoice(
      member: members(:jane),
      date: Date.new(2024, 5, 1),
      entity_type: "NewMemberFee",
      items_attributes: {
        "0" => { description: "Empty baskets", amount: 33 }
      })
    login admins(:super)

    get root_path

    assert_response :success
    totals = InvoiceTotal.all(Current.fiscal_year)
    invoiced_subtotal = totals[-3].price
    remaining = totals[-2].price
    projected_total = totals[-1].price

    assert_equal 92, invoiced_subtotal
    assert_equal invoiced_subtotal + remaining, projected_total

    assert_select ".data-table-invoice-total" do
      assert_select "a[href='#{invoices_path(scope: :all, q: { entity_type_in: "NewMemberFee", during_year: 2024 })}']",
        text: I18n.t("invoices.entity_type.new_member_fee")
      assert_select "tr", text: /New member fee.*33\.00/
      assert_select "tr:nth-last-child(3) td.col-num", text: "92.00"
      assert_select "tr:last-child td.col-num", text: "CHF\u00A0#{format("%.2f", projected_total)}"
    end
    assert_select ".data-table-total tr:last-child td.col-num", text: "CHF\u00A092.00"
  end

  test "billing panel keeps current-FY NewMemberFee row when feature is disabled and hides past-FY-only fees" do
    travel_to "2024-05-01"
    create_invoice(
      member: members(:jane),
      date: Date.new(2023, 5, 1),
      entity_type: "NewMemberFee",
      items_attributes: {
        "0" => { description: "Empty baskets", amount: 33 }
      })
    org(features: Current.org.features - [ :new_member_fee ])
    login admins(:super)

    get root_path

    assert_response :success
    assert_select ".data-table-invoice-total a", text: I18n.t("invoices.entity_type.new_member_fee"), count: 0
    assert_select ".data-table-invoice-total tr:nth-last-child(3) td.col-num", text: "59.00"

    create_invoice(
      member: members(:anna),
      date: Date.new(2024, 5, 1),
      entity_type: "NewMemberFee",
      items_attributes: {
        "0" => { description: "Empty baskets", amount: 33 }
      })

    get root_path

    assert_response :success
    assert_select ".data-table-invoice-total a", text: I18n.t("invoices.entity_type.new_member_fee"), count: 1
    assert_select ".data-table-invoice-total tr:nth-last-child(3) td.col-num", text: "92.00"
    assert_select ".data-table-total tr:last-child td.col-num", text: "CHF\u00A092.00"
  end
end
