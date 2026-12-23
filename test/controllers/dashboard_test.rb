# frozen_string_literal: true

require "test_helper"

class DashboardTest < ActionDispatch::IntegrationTest
  include ActiveAdmin::MenuBadgeHelper

  setup do
    host! "admin.acme.test"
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
    assert_select ".calendar-nav-control[href='/?week=2024-W13']"
    assert_select ".calendar-nav-control[href='/?week=2024-W15']"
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
    assert_select ".calendar-day.is-event a.calendar-date", text: "15"
    assert_select ".calendar-nav-control[href='/']"
    assert_select ".calendar-nav-control[href='/?week=2024-W14']"
    assert_select ".calendar-nav-control[href='/?week=2024-W16']"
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

  test "next delivery marks totals that include absences" do
    travel_to "2024-04-01"
    Current.org.update!(delivery_basket_counts_include_absences: true)
    baskets(:anna_1).update_columns(state: "absent", quantity: 2)
    login admins(:super)

    get root_path

    assert_response :success
    assert_select ".delivery-totals sup.delivery-total-mark", text: "*"
    assert_select ".delivery-footer .is-italic", text: I18n.t("delivery.absences_included_mark")
    assert_select ".delivery-footer a", text: "2 absences"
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

  test "site header shows pending badges and points parent and resource links to pending scopes" do
    travel_to "2024-09-01" do
      pending_shop_orders_path = shop_orders_path(
        scope: :pending,
        q: { _delivery_gid_eq: Shop::Order.pending.first.delivery_gid })

      login admins(:super)
      get root_path

      assert_response :success
      assert_select "#navbar-dropdown" do
        assert_select "[data-menu-badge='members']", text: Member.pending.count.to_s
        assert_select "[data-menu-badge='shop']", text: Shop::Order.pending.count.to_s
        assert_select "[data-menu-badge='activities']", text: ActivityParticipation.pending.count.to_s

        assert_select "a[href=?] > [data-menu-badge='members']", members_path(scope: :pending), text: Member.pending.count.to_s
        assert_select "li[data-item-id='shop_orders'] a > [data-menu-badge='shop']", text: Shop::Order.pending.count.to_s
        assert_select "li[data-item-id='activity_participations'] a > [data-menu-badge='activities']", text: ActivityParticipation.pending.count.to_s

        assert_select "a[href=?]", members_path(scope: :pending)
        assert_select "a[href=?]", pending_shop_orders_path
        assert_select "a[href=?]", activity_participations_path(scope: :pending)
      end

      assert_select "li[data-item-id='navshop'] a#dropdownHoverButton-navshop[href=?]", pending_shop_orders_path
      assert_select "li[data-item-id='activities_human_name'] a#dropdownHoverButton-activities_human_name[href=?]", activity_participations_path(scope: :pending)
    end
  end

  test "site header hides pending badges when zero and links desktop parents to first child except other" do
    travel_to "2024-09-01" do
      Member.pending.update_all(state: "active")
      Shop::Order.pending.update_all(state: "invoiced")
      ActivityParticipation.pending.update_all(state: "validated")

      login admins(:super)
      get root_path

      assert_response :success
      assert_select "#navbar-dropdown [data-menu-badge]", count: 0
      assert_select "li[data-item-id='navshop'] a#dropdownHoverButton-navshop[href=?]", smart_or_pending_shop_orders_path
      assert_select "li[data-item-id='activities_human_name'] a#dropdownHoverButton-activities_human_name[href=?]", current_year_or_pending_activity_participations_path
      assert_select "li[data-item-id='navbilling'] a#dropdownHoverButton-navbilling[href=?]", invoices_path
      assert_select "li[data-item-id='email'] a#dropdownHoverButton-email[href=?]", newsletters_path
      assert_select "li[data-item-id='other'] button#dropdownHoverButton-other"
      assert_select "li[data-item-id='other'] a#dropdownHoverButton-other", count: 0
    end
  end

  test "site header renders accessible navigation controls, disclosure buttons, and sorted other menu" do
    login admins(:super)
    get root_path

    assert_response :success
    assert_select "button.admin-menu-toggle[type='button'][aria-expanded='false'][aria-controls='navbar-dropdown']" do
      assert_select "svg.admin-menu-toggle-icon--open[aria-hidden='true']"
      assert_select "svg.admin-menu-toggle-icon--close[aria-hidden='true']"
    end

    assert_select "nav#navbar-dropdown[aria-label=?]", I18n.t("accessibility.active_admin.main_menu") do
      assert_select "svg.admin-nav-icon:not([aria-hidden='true'])", count: 0

      assert_select "li[data-item-id='navbilling'][data-controller='nav-dropdown']" do
        assert_select "a#dropdownHoverButton-navbilling[href=?]", invoices_path
        assert_select "button.admin-nav-disclosure[type='button'][aria-expanded='false'][aria-controls='navbilling'][aria-label=?]",
          I18n.t("accessibility.active_admin.submenu", menu: I18n.t("active_admin.menu.billing"))
      end

      assert_select "li[data-item-id='other'][data-controller='nav-dropdown']" do
        assert_select "button#dropdownHoverButton-other[type='button'][aria-expanded='false'][aria-controls='other']" do
          assert_select "svg title", text: I18n.t("active_admin.menu.other")
        end
        assert_select "ul#other[data-controller='menu-sorting']"
        assert_select "ul.admin-nav-mobile-list[data-controller='menu-sorting']"
      end
    end

    desktop_other = css_select("ul#other li a").map { |node| node.text.strip }
    mobile_other = css_select("li[data-item-id='other'] ul.admin-nav-mobile-list li a").map { |node| node.text.strip }
    assert_equal desktop_other.sort_by(&:downcase), desktop_other
    assert_equal desktop_other, mobile_other
  end

  test "site header marks active submenu child with aria-current on desktop and mobile" do
    login admins(:super)
    get payments_path

    assert_response :success
    assert_select "li[data-item-id='navbilling']" do
      assert_select ".admin-nav-parent.is-current"
      assert_select "a#dropdownHoverButton-navbilling[aria-current]", count: 0
      assert_select "ul#navbilling a[href=?][aria-current='page']", payments_path
      assert_select "ul.admin-nav-mobile-list a[href=?][aria-current='page']", payments_path
    end
  end

  test "index sidebar mobile filters drawer exposes dialog semantics and aria states" do
    login admins(:super)
    get members_path

    assert_response :success
    assert_select ".mobile-drawer-filters[data-controller='mobile-drawer']" do
      assert_select "button.mobile-drawer-filters-btn[type='button'][aria-expanded='false'][aria-controls='mobile-drawer-filters-panel']"
      assert_select "#mobile-drawer-filters-panel.mobile-drawer-panel[role='dialog'][aria-modal='true'][aria-labelledby='mobile-drawer-filters-title'][tabindex='-1']" do
        assert_select "h3#mobile-drawer-filters-title.admin-drawer-title"
        assert_select "button.admin-drawer-close[type='button']"
      end
    end
  end

  test "exposes one page heading, landmarks, and named header actions" do
    login admins(:super)

    get root_path

    assert_response :success
    assert_select "a.skip-link[href='#main-content']", text: I18n.t("accessibility.active_admin.skip_to_content")
    assert_select "header.admin-bar", count: 1
    assert_select "nav#navbar-dropdown[aria-label='#{I18n.t("accessibility.active_admin.main_menu")}']", count: 1
    assert_select "main#main-content", count: 1
    assert_select "footer.admin-footer", count: 1
    assert_select "main#main-content h1.admin-page-title", count: 1
    assert_select "h1", count: 1
    assert_select "h2.admin-page-title", count: 0
    assert_select "a.admin-header-action[href='#{organization_path}'][aria-label='#{I18n.t("active_admin.settings")}']"
    assert_select "button#user-menu-button[aria-label='#{I18n.t("accessibility.active_admin.user_menu")}']"
    assert_select "a.admin-header-action[aria-label='#{I18n.t("active_admin.site_header.analytics")}']"
    assert_select "label.sr-only[for='admin-search-input']", text: I18n.t("search.title")
    assert_select "input#admin-search-input[role=combobox][aria-expanded=false]"
    assert_select "button.search-field-close[aria-label='#{I18n.t("accessibility.active_admin.close")}']"
    assert_select "[data-search-modal-target=shortQuery].is-hidden", text: I18n.t("search.min_length_hint")
    assert_select "[data-search-modal-target=status][role=status][aria-live=polite]", count: 1
    assert_select "button[data-search-modal-target=trigger][title='#{I18n.t("search.trigger_title_other")}'][aria-label='#{I18n.t("search.title")}'][aria-keyshortcuts='Meta+K Control+K']"
  end

  test "updates page keeps a single h1 and demotes update headings" do
    login admins(:super)

    get updates_path

    assert_response :success
    assert_select "h1", count: 1
    assert_select "main#main-content h1.admin-page-title", count: 1
    assert_select ".update .markdown h1", count: 0
    assert_select ".update .markdown > h2:first-child"
  end

  test "logged out page exposes a single main landmark and heading" do
    get login_path

    assert_response :success
    assert_select "main.admin-guest-main", count: 1
    assert_select "footer.admin-guest-footer", count: 1
    assert_select "h1", count: 1
  end

  test "names the billing snapshots menu" do
    login admins(:super)
    snapshot = Billing::Snapshot.create!(
      file: {
        io: StringIO.new("xlsx"),
        filename: "billing.xlsx",
        content_type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
      })

    get root_path

    label = I18n.t("active_admin.page.index.quarterly_snapshots")
    assert_select "button#billing-snapshots-button[type=button][aria-expanded=false][aria-controls=billing-snapshots-menu][aria-haspopup=dialog][aria-label=?]", label
    assert_select "#billing-snapshots-menu[role=dialog][aria-modal=false][aria-labelledby=billing-snapshots-button]"
    assert_select "#billing-snapshots-menu ul.admin-billing-snapshots-list li a.export-link[href=?][data-turbo=false]", billing_snapshot_path(snapshot) do |links|
      assert_select links.first, "svg.export-link-icon"
      assert_select links.first, "span.export-link-label", text: I18n.l(snapshot.created_at.to_date, format: :number)
    end
  end

  test "excludes billing snapshots without an attached file from the dashboard menu" do
    login admins(:super)
    orphaned = Billing::Snapshot.create!(created_at: 1.day.ago)
    attached = Billing::Snapshot.create!(
      created_at: 2.days.ago,
      file: {
        io: StringIO.new("xlsx"),
        filename: "billing.xlsx",
        content_type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
      })

    get root_path

    assert_response :success
    assert_select "#billing-snapshots-menu a[href=?]", billing_snapshot_path(attached)
    assert_select "#billing-snapshots-menu a[href=?]", billing_snapshot_path(orphaned), count: 0
  end

  test "hides the billing snapshots menu when only snapshots without files exist" do
    login admins(:super)
    Billing::Snapshot.create!

    get root_path

    assert_response :success
    assert_select "#billing-snapshots-button", count: 0
    assert_select "#billing-snapshots-menu", count: 0
  end

  test "renders zero counts, stacked basket size headers, and unified export links" do
    travel_to "2024-04-01"
    login admins(:super)

    get root_path

    assert_response :success
    assert_select ".count-value", text: "0"
    assert_select ".count-value", text: "–", count: 0
    assert_select "th .basket-size-names > span", minimum: 2
    assert_select ".panel-actions a.export-link", text: "CSV" do |links|
      assert_select links.first, "svg.export-link-icon"
    end
    assert_select ".panel-actions a.export-link", text: "XLSX"
    assert_select ".panel-actions a.export-link", text: "PDF"
  end

  test "billing panel keeps prefix currency symbol on German EUR total rows for digit alignment" do
    travel_to "2024-05-01"
    german_org
    admins(:super).update!(language: "de")
    login admins(:super)

    get root_path

    assert_response :success
    totals = InvoiceTotal.all(Current.fiscal_year)
    projected_total = totals[-1].price
    payment_total = PaymentTotal.all(Current.fiscal_year).last.price

    assert_select ".data-table-invoice-total tr:last-child td.col-num",
      text: "€\u00A0#{format("%.2f", projected_total)}"
    assert_select ".data-table-total tr:last-child td.col-num",
      text: "€\u00A0#{format("%.2f", payment_total)}"
  end
end
