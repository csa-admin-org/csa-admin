# frozen_string_literal: true

require "test_helper"

class UpdatesControllerTest < ActionDispatch::IntegrationTest
  TURBO_STREAM_ACCEPT = "#{Mime[:turbo_stream]}, #{Mime[:html]}, application/xhtml+xml"

  setup do
    host! "admin.acme.test"
  end

  test "requires authentication for updates and year pages" do
    get updates_path
    assert_redirected_to login_path

    get updates_year_path(2026)
    assert_redirected_to login_path
  end

  test "index renders first 10 updates, marks as read, highlights unread, and renders show more" do
    all_updates = Update.all
    admin = admins(:super)
    admin.update!(latest_update_read: all_updates[2].name)
    login admin

    get updates_path

    assert_response :success
    assert_select "h1.admin-page-title", text: I18n.t("active_admin.site_footer.updates")
    assert_select ".admin-breadcrumb-list", count: 0
    assert_select "#updates .update", count: 10
    assert_select "#updates .update-date.is-unread", count: 2
    assert_select "#updates ##{all_updates[0].name} .update-date.is-unread", count: 1
    assert_select "#updates ##{all_updates[1].name} .update-date.is-unread", count: 1
    assert_select "#updates ##{all_updates[2].name} .update-date.is-unread", count: 0
    assert_select "#updates-show-more a[href='#{updates_path(offset: 10)}'][data-turbo-stream='true'][data-turbo-prefetch='false']" do
      assert_select "svg[aria-hidden='true']", count: 1
      assert_select "span", text: I18n.t("active_admin.page.index.updates_show_more")
    end
    assert_select ".admin-header-unread", count: 0
    assert_select ".admin-footer-unread", count: 0
    assert_equal all_updates.first.name, admin.reload.latest_update_read
  end

  test "index paginates 10 updates via turbo stream and removes show more at the end" do
    all_updates = Update.all
    admin = admins(:super)
    admin.update!(latest_update_read: all_updates.first.name)
    login admin

    get updates_path(offset: 10), headers: { "Accept" => TURBO_STREAM_ACCEPT }

    assert_response :success
    assert_equal Mime[:turbo_stream].to_s, response.media_type
    assert_select "turbo-stream[action='append'][target='updates']" do
      assert_select ".update", count: 10
      assert_select "##{all_updates[10].name}", count: 1
      assert_select "##{all_updates[19].name}", count: 1
    end
    assert_select "turbo-stream[action='replace'][target='updates-show-more']" do
      assert_select "a[href='#{updates_path(offset: 20)}'][data-turbo-stream='true']", count: 1
    end

    last_offset = ((all_updates.size - 1) / Update::PER_PAGE) * Update::PER_PAGE
    expected_remaining = all_updates.size - last_offset

    get updates_path(offset: last_offset), headers: { "Accept" => TURBO_STREAM_ACCEPT }

    assert_response :success
    assert_select "turbo-stream[action='append'][target='updates']" do
      assert_select ".update", count: expected_remaining
      assert_select "##{all_updates.last.name}", count: 1
    end
    assert_select "turbo-stream[action='remove'][target='updates-show-more']", count: 1
  end

  test "index offset pagination highlights unread items, does not mark as read, and handles edge params" do
    all_updates = Update.all
    admin = admins(:super)
    admin.update!(latest_update_read: all_updates[12].name)
    login admin

    get updates_path(offset: 10), headers: { "Accept" => TURBO_STREAM_ACCEPT }

    assert_response :success
    assert_select "turbo-stream[action='append'][target='updates']" do
      assert_select "##{all_updates[10].name} .update-date.is-unread", count: 1
      assert_select "##{all_updates[11].name} .update-date.is-unread", count: 1
      assert_select "##{all_updates[12].name} .update-date.is-unread", count: 0
    end
    assert_equal all_updates[12].name, admin.reload.latest_update_read

    get updates_path(offset: 9999), headers: { "Accept" => TURBO_STREAM_ACCEPT }

    assert_response :success
    assert_select "turbo-stream[action='append'][target='updates'] .update", count: 0
    assert_select "turbo-stream[action='remove'][target='updates-show-more']", count: 1

    get updates_path(offset: -5)
    assert_response :success
    assert_select "#updates .update", count: 10

    get "/updates?offset[]=10"
    assert_response :success
    assert_select "#updates .update", count: 10

    get "/updates?year=1999"
    assert_response :success
    assert_select "h1.admin-page-title", text: I18n.t("active_admin.site_footer.updates")
    assert_select "#updates .update", count: 10
  end

  test "latest year page renders all updates for that year, marks as read, and links back to updates" do
    latest_year = Update.years.first
    older_year = Update.years.second
    latest_updates = Update.for_year(latest_year)
    older_updates = Update.for_year(older_year)
    admin = admins(:external)
    admin.update!(latest_update_read: latest_updates[1].name)
    login admin

    get updates_year_path(latest_year)

    assert_response :success
    assert_select "h1.admin-page-title", text: I18n.t("active_admin.page.index.updates_year_title", year: latest_year)
    assert_select ".admin-breadcrumb-list a[href='#{updates_path}'][data-turbo-prefetch='false']",
      text: I18n.t("active_admin.site_footer.updates")
    assert_select "#updates .update", count: latest_updates.size
    assert_select "#updates ##{latest_updates.first.name} .update-date.is-unread", count: 1
    assert_select "#updates ##{latest_updates.last.name}", count: 1
    assert_select "#updates ##{older_updates.first.name}", count: 0
    assert_select "#updates-show-more", count: 0
    assert_select ".updates-footer a[href='#{updates_path}'][data-turbo-prefetch='false']" do
      assert_select "svg[aria-hidden='true']", count: 1
      assert_select "span", text: I18n.t("active_admin.page.index.updates_all")
    end
    assert_select ".admin-header-unread", count: 0
    assert_select ".admin-footer-unread", count: 0
    assert_equal latest_updates.first.name, admin.reload.latest_update_read
  end

  test "2026 year page renders localized titles and content in all supported locales" do
    admin = admins(:super)
    login admin

    expected_titles = {
      en: "Updates 2026",
      fr: "Mises à jour 2026",
      de: "Aktualisierungen 2026",
      it: "Aggiornamenti 2026",
      nl: "Updates 2026"
    }

    expected_titles.each do |locale, expected_title|
      admin.update!(language: locale.to_s)

      get updates_year_path(2026)

      assert_response :success
      assert_select "h1.admin-page-title", text: expected_title
      assert_select "#updates .update", count: Update.for_year(2026).size
    end
  end

  test "older year page does not clear unread newer updates or mis-highlight older ones" do
    all_updates = Update.all
    older_year = Update.years.second
    older_updates = Update.for_year(older_year)
    admin = admins(:super)
    admin.update!(latest_update_read: all_updates[2].name)
    login admin

    get updates_year_path(older_year)

    assert_response :success
    assert_select "h1.admin-page-title", text: I18n.t("active_admin.page.index.updates_year_title", year: older_year)
    assert_select "#updates .update", count: older_updates.size
    assert_select "#updates .update-date.is-unread", count: 0
    assert_select ".admin-header-unread", count: 1
    assert_select ".admin-footer-unread", count: 1
    assert_equal all_updates[2].name, admin.reload.latest_update_read
  end

  test "invalid or empty years return 404 without marking updates as read" do
    all_updates = Update.all
    admin = admins(:super)
    admin.update!(latest_update_read: all_updates[2].name)
    login admin

    %w[/updates/1999 /updates/2099 /updates/abc /updates/26].each do |path|
      get path

      assert_response :not_found
    end

    assert_equal all_updates[2].name, admin.reload.latest_update_read
  end

  test "year page rejects turbo stream format without marking updates as read" do
    all_updates = Update.all
    admin = admins(:super)
    admin.update!(latest_update_read: all_updates[2].name)
    login admin

    get updates_year_path(2026), headers: { "Accept" => Mime[:turbo_stream].to_s }

    assert_response :unsupported_media_type
    assert_equal all_updates[2].name, admin.reload.latest_update_read
  end
end
