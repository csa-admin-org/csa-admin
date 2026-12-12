# frozen_string_literal: true

require "test_helper"

class Members::AccountsControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "members.acme.test"
  end

  def login_as_admin_originated(member, admin: admins(:ultra))
    sign_in(member, admin: admin)
  end

  test "edit renders for an admin-originated session" do
    login_as_admin_originated(members(:john))

    get edit_members_account_path

    assert_response :success
    assert_select "form[action='#{members_account_path}']"
    assert_select ".member-read-only-banner span",
      text: I18n.t("members.read_only_sessions.alert")
    assert_select ".member-read-only-banner form[action='#{members_logout_path}'] button[aria-label='#{I18n.t("layouts.members.header.logout")}']"
    assert_select ".member-read-only-banner .member-logout-label", false
  end

  test "update is blocked for an admin-originated session" do
    member = members(:john)
    login_as_admin_originated(member)

    assert_no_changes -> { member.reload.name } do
      patch members_account_path,
        params: { member: { name: "John Updated" } },
        headers: { "HTTP_REFERER" => edit_members_account_path }
    end

    assert_redirected_to edit_members_account_path
    assert_equal I18n.t("members.read_only_sessions.alert"), flash[:alert]
  end

  test "update is allowed for an admin-originated session in development" do
    member = members(:john)
    login_as_admin_originated(member)

    with_rails_env("development") do
      get edit_members_account_path
      assert_response :success
      assert_select ".member-read-only-banner", count: 0

      assert_changes -> { member.reload.name }, to: "John Updated" do
        patch members_account_path, params: {
          member: { name: "John Updated" }
        }
      end
    end

    assert_redirected_to members_account_path
  end

  test "update is allowed for an admin-originated session on a demo tenant" do
    member = members(:john)
    login_as_admin_originated(member)

    Tenant.stub(:demo?, true) do
      get edit_members_account_path
      assert_response :success
      assert_select ".member-read-only-banner", count: 0

      assert_changes -> { member.reload.name }, to: "John Updated" do
        patch members_account_path, params: {
          member: { name: "John Updated" }
        }
      end
    end

    assert_redirected_to members_account_path
  end

  test "show lists the current reduction card on one line" do
    travel_to "2024-06-01"
    org(features: Current.org.features | [ "price_reductions" ])
    member = members(:john)
    card_type = grant_card_reduction!(member, names: { "en" => "Caritas" })
    unused = PriceReductionCard.create!(
      names: { "en" => "Culture card" },
      require_name: false,
      require_number: true,
      require_expires_on: false)
    MemberCard.create!(
      member: member,
      price_reduction_card: card_type,
      name: "John",
      number: "QA-0006",
      expires_on: Date.new(2026, 9, 30))
    MemberCard.create!(
      member: member,
      price_reduction_card: unused,
      number: "CC-4242")
    login(member)

    get members_account_path

    assert_response :success
    assert_select ".account-row", text: /Card: Caritas/ do
      assert_select ".is-muted", text: "•••0006"
    end
    assert_select ".account-row", text: /Cards/, count: 0
    assert_select ".account-row", text: /Culture card/, count: 0
    assert_select ".account-row", text: /2026/, count: 0
  end

  test "edit renders only the card required by the current reduction" do
    travel_to "2024-06-01"
    org(features: Current.org.features | [ "price_reductions" ])
    member = members(:john)
    grant_card_reduction!(member, names: { "en" => "Caritas" })
    PriceReductionCard.create!(
      names: { "en" => "Culture card" },
      require_name: true,
      require_number: true,
      require_expires_on: true)
    login(member)

    get edit_members_account_path

    assert_response :success
    assert_select "fieldset#card"
    assert_select "legend.form-label", text: "Card: Caritas"
    assert_select "legend.form-label", text: /Culture card/, count: 0
    assert_select ".reduction-card-copy",
      text: I18n.t("members.accounts.cards.hint")
    assert_select "input[name='member[member_cards_attributes][][name]'][required]"
    assert_select "input[name='member[member_cards_attributes][][number]'][required]"
    assert_select "input[name='member[member_cards_attributes][][expires_on]']", count: 0
  end

  test "edit hides card fields when the current reduction has no card" do
    travel_to "2024-06-01"
    org(features: Current.org.features | [ "price_reductions" ])
    PriceReductionCard.create!(
      names: { "en" => "Culture card" },
      require_name: true,
      require_number: true,
      require_expires_on: true)
    login(members(:john))

    get edit_members_account_path

    assert_response :success
    assert_select "fieldset.reduction-card", count: 0
    assert_select "input[name='member[member_cards_attributes][][name]']", count: 0
  end

  test "update saves the current reduction card and ignores a posted type or id" do
    travel_to "2024-06-01"
    org(features: Current.org.features | [ "price_reductions" ])
    member = members(:john)
    card_type = grant_card_reduction!(member, names: { "en" => "Caritas" })
    unused = PriceReductionCard.create!(
      names: { "en" => "Culture card" },
      require_name: true,
      require_number: true,
      require_expires_on: false)
    current = MemberCard.create!(
      member: member,
      price_reduction_card: card_type,
      name: "John",
      number: "QA-0001")
    other = MemberCard.create!(
      member: member,
      price_reduction_card: unused,
      name: "Kept",
      number: "CC-4242")
    login(member)

    patch members_account_path, params: {
      member: {
        name: member.name,
        member_cards_attributes: [
          {
            id: other.id,
            price_reduction_card_id: unused.id,
            name: "Retyped",
            number: "CC-99"
          }
        ]
      }
    }

    assert_redirected_to members_account_path
    other.reload
    assert_equal unused.id, other.price_reduction_card_id
    assert_equal "CC-4242", other.number
    current.reload
    assert_equal card_type.id, current.price_reduction_card_id
    assert_equal "Retyped", current.name
    assert_equal "CC-99", current.number
    assert_equal 2, member.reload.member_cards.count
  end

  test "update leaves card fields the form does not post" do
    travel_to "2024-06-01"
    org(features: Current.org.features | [ "price_reductions" ])
    member = members(:john)
    card_type = grant_card_reduction!(member, names: { "en" => "Caritas" })
    card = MemberCard.create!(
      member: member,
      price_reduction_card: card_type,
      name: "John",
      number: "QA-0001",
      expires_on: Date.new(2026, 9, 30))
    login(member)

    patch members_account_path, params: {
      member: {
        name: member.name,
        member_cards_attributes: [
          { number: "QA-0006" }
        ]
      }
    }

    assert_redirected_to members_account_path
    card.reload
    assert_equal "QA-0006", card.number
    assert_equal "John", card.name
    assert_equal Date.new(2026, 9, 30), card.expires_on
  end

  test "logout remains allowed for an admin-originated session" do
    session = login_as_admin_originated(members(:john))

    delete members_logout_path

    assert_redirected_to members_login_path
    assert session.reload.revoked?
  end

  test "update edits current member data and records audit" do
    travel_to "2024-01-01"
    member = members(:john)
    login(member)

    patch members_account_path, params: {
      member: {
        name: "John & Jane Doe",
        zip: "12345",
        city: "Villar",
        country_code: "DE",
        delivery_note: "Code 1234, 3rd floor"
      }
    }

    assert_redirected_to members_account_path
    follow_redirect!
    assert_response :success
    assert_select ".account-row", text: /John & Jane Doe/
    assert_select ".account-row", text: /Nowhere 42\s*12345 Villar/
    assert_select ".account-row", text: /Code 1234, 3rd floor/

    assert_equal "Code 1234, 3rd floor", member.reload.delivery_note
    assert_equal({
      "zip" => [ "1234", "12345" ],
      "city" => [ "City", "Villar" ],
      "country_code" => [ "CH", "DE" ],
      "name" => [ "John Doe", "John & Jane Doe" ],
      "delivery_note" => [ nil, "Code 1234, 3rd floor" ]
    }, member.audits.last.audited_changes)
  end

  test "update edits shop depot" do
    member = members(:mary)
    member.update!(shop_depot_id: farm_id)
    login(member)

    get members_account_path
    assert_response :success
    assert_select ".account-row.is-shop", text: /Our farm/

    get edit_members_account_path
    assert_response :success
    assert_select "input[name='member[shop_depot_id]'][value='#{bakery_id}']"

    assert_changes -> { member.reload.shop_depot_id }, to: bakery_id do
      patch members_account_path, params: {
        member: { shop_depot_id: bakery_id }
      }
    end

    assert_redirected_to members_account_path
    follow_redirect!
    assert_select ".account-row.is-shop", text: /Bakery/
  end

  test "update edits different billing address" do
    member = members(:john)
    member.update!(
      billing_name: "Acme Doe",
      billing_street: "Acme Street 42",
      billing_city: "Acme City",
      billing_zip: "1234")
    login(member)

    get members_account_path
    assert_response :success
    assert_select ".account-row", text: /Acme Doe/
    assert_select ".account-row", text: /Acme Street 42/

    get edit_members_account_path
    assert_response :success
    assert_select "input#member_different_billing_info[checked]"

    patch members_account_path, params: {
      member: {
        different_billing_info: "1",
        billing_name: "Acme Corp."
      }
    }

    assert_redirected_to members_account_path
    follow_redirect!
    assert_select ".account-row", text: /Acme Corp\./
  end

  test "show marks the account link as the current page" do
    login(members(:john))

    get members_account_path

    assert_response :success
    assert_select "a.skip-link[href='#member-main']"
    assert_select "button.member-menu-toggle[aria-expanded='false'][aria-controls='member-nav']"
    assert_select "nav#member-nav" do
      assert_select "h2", count: 0
    end
    assert_select "a.member-account-link[aria-current='page']"
    assert_select ".member-nav-title", text: members(:john).name
  end

  test "update with a blank zip describes the error" do
    login(members(:john))

    patch members_account_path, params: { member: { zip: "" } }

    assert_response :unprocessable_entity
    assert_select "input#member_zip[aria-invalid='true']"
    assert_match "member_zip-error", css_select("input#member_zip").first["aria-describedby"]
    assert_select "span.error#member_zip-error"
  end

  test "edit renders accessible theme icon select" do
    member = members(:john)
    login(member)

    get edit_members_account_path

    assert_response :success
    assert_select "label#member_theme_label[for='member_theme_button']" do
      assert_select "abbr[title=?]", I18n.t("formtastic.required")
    end
    assert_select "button#member_theme_button[aria-haspopup='listbox'][aria-expanded='false'][aria-controls='member_theme_listbox'][aria-labelledby='member_theme_label member_theme_value']"
    assert_select "div#member_theme_listbox[role='listbox'][aria-labelledby='member_theme_label']" do
      assert_select "button[role='option'][tabindex='-1']", count: 3
      assert_select "button[role='option'][data-value='#{member.theme}'][aria-selected='true']", count: 1
    end
  end

  test "show renders divider outside account lists" do
    login(members(:john))

    get members_account_path
    assert_response :success
    assert_select "ul.account-list", count: 2
    assert_select "ul > hr", count: 0
    assert_select "section > hr.rule", count: 1
  end

  private

  def grant_card_reduction!(member, names:)
    card_type = PriceReductionCard.create!(
      names: names,
      require_name: true,
      require_number: true,
      require_expires_on: false)
    reduction = PriceReduction.create!(
      names: names,
      percentage: 30,
      price_reduction_card: card_type)
    MembershipPriceReduction.create!(
      membership: member.current_or_future_membership,
      price_reduction: reduction,
      percentage: 30,
      amount: 10)
    card_type
  end
end
