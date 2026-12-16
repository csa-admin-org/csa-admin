# frozen_string_literal: true

require "test_helper"

class HandbookControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "admin.acme.test"
  end

  test "renders handbook page and respects admin locale" do
    admin = admins(:super)
    login admin

    get handbook_page_path(:getting_started)

    assert_response :success
    assert_select "h1.admin-page-title", text: "Getting Started"

    admin.update!(language: "fr")

    get handbook_page_path(:price_reductions)

    assert_response :success
    assert_select "h1.admin-page-title", text: I18n.t("features.price_reductions", locale: :fr)
  end

  test "handbook tables are wrapped so they can scroll without widening the page" do
    login admins(:super)

    get handbook_page_path(:maps)

    assert_response :success
    assert_select ".markdown.content-page > .markdown-table > table", count: 1
    assert_select ".markdown-table code", text: "?style=bright"
    assert_select ".markdown-table code", text: "?marker_color=4f8a10"
    assert_select ".markdown-table code", text: "?controls=geolocate,zoom"

    get handbook_page_path(:emails)

    assert_response :success
    assert_select ".markdown.content-page > .markdown-table > table", count: 4
    assert_select ".markdown-table code", text: "membership.activity_participations_demanded_count"
  end

  test "swiss billing page renders the IBAN warning callout" do
    login admins(:super)

    get handbook_page_path(:billing)

    assert_response :success
    assert_select "blockquote.markdown-callout", count: 1 do
      assert_select "svg.markdown-callout-icon[aria-hidden='true']"
      assert_select "p", text: /You must enter the regular account IBAN, not the QR-IBAN/
      assert_select "a[href='#qr-iban']", text: "QR-IBAN"
    end
    assert_select "blockquote:not(.markdown-callout)", minimum: 1
    assert_no_match "[!WARNING]", response.body
  end

  test "billing page renders the EBICS identifier mapping table and worked example" do
    login admins(:super)

    get handbook_page_path(:billing)

    assert_response :success
    assert_select "h4#ebics-identifiers"
    assert_select ".markdown-table td", text: /Kunden-ID/
    assert_select ".markdown-table td strong", text: "Client/Contract/Partner ID"
    assert_select ".markdown-table td strong", text: "Participant/User ID"
    assert_select "code", text: "https://ebics.example.com/ebics"
    assert_select "code", text: "EXAMPLE"
    assert_select "code", text: "MV123456"
    assert_select "code", text: "MUSTERMA"
  end

  test "mobile pages drawer exposes dialog semantics and aria states" do
    login admins(:super)

    get handbook_page_path(:getting_started)

    assert_response :success
    assert_select ".mobile-drawer.mobile-drawer-pages[data-controller='mobile-drawer']" do
      assert_select "button.mobile-drawer-pages-btn[type='button'][aria-expanded='false'][aria-controls='mobile-drawer-handbook-panel']"
      assert_select "button.mobile-drawer-btn", count: 0
      assert_select "#mobile-drawer-handbook-panel.mobile-drawer-panel[role='dialog'][aria-modal='true'][aria-labelledby='mobile-drawer-handbook-title'][tabindex='-1']" do
        assert_select "h3#mobile-drawer-handbook-title.admin-drawer-title"
        assert_select "button.admin-drawer-close[type='button']"
      end
    end
  end
end
