# frozen_string_literal: true

require "test_helper"

class MembersControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "admin.acme.test"
  end

  def member_mail_delivery_count(action)
    MailDelivery.where(mailable_type: "Member", action: action).count
  end

  test "show names the sessions action link" do
    member = members(:jane)
    login admins(:ultra)

    get member_path(member)

    assert_response :success
    assert_select "a.action-item-button[href=?][title=?]",
      m_sessions_path(q: { member_id_eq: member.id }, scope: :all),
      Session.model_name.human(count: 2)
  end

  test "show resend welcome email is hidden for pending members" do
    member = members(:aria)
    member.update!(state: "pending", validated_at: nil)
    mail_templates(:member_validated).update!(active: true)
    login admins(:super)

    get member_path(member)

    assert_response :success
    assert_select "form[action='#{resend_welcome_email_member_path(member)}']", false
  end

  test "resend welcome email delivers member activated" do
    travel_to "2024-05-01"
    mail_templates(:member_activated).update!(active: true)
    members(:jane).update_columns(activated_at: Time.current)
    login admins(:super)

    assert_difference -> { member_mail_delivery_count("activated") }, 1 do
      post resend_welcome_email_member_path(members(:jane))
    end

    assert_redirected_to member_path(members(:jane))
  end

  test "resend welcome email delivers member validated for waiting members" do
    mail_templates(:member_validated).update!(active: true)
    members(:aria).update_columns(validated_at: Time.current)
    login admins(:super)

    assert_difference -> { member_mail_delivery_count("validated") }, 1 do
      post resend_welcome_email_member_path(members(:aria))
    end

    assert_redirected_to member_path(members(:aria))
  end

  test "show resend welcome email stays available after an admin session" do
    travel_to "2024-05-01"
    mail_templates(:member_activated).update!(active: true)
    members(:jane).update_columns(activated_at: Time.current)
    Session.create!(
      member: members(:jane),
      admin: admins(:super),
      email: admins(:super).email,
      remote_addr: "127.0.0.1",
      user_agent: "Test Browser",
      last_used_at: Time.current)
    login admins(:super)

    get member_path(members(:jane))

    assert_response :success
    assert_select "form[action='#{resend_welcome_email_member_path(members(:jane))}']"
  end

  test "edit renders card fields and index filters by card" do
    travel_to "2024-05-01"
    org(features: Current.org.features | [ "price_reductions" ])
    card_type = PriceReductionCard.create!(
      names: { "en" => "Culture card" },
      require_name: true,
      require_number: false,
      require_expires_on: true)
    other = PriceReductionCard.create!(
      names: { "en" => "Other" },
      require_name: false,
      require_number: true,
      require_expires_on: false)
    member = members(:jane)
    MemberCard.create!(
      member: member,
      price_reduction_card: card_type,
      name: "Jane",
      number: "CC-4242",
      expires_on: Date.new(2023, 12, 31))
    login admins(:super)

    get edit_member_path(member)

    assert_response :success
    assert_select "select[name*='price_reduction_card_id'] option[selected][value=?]", card_type.id.to_s
    assert_select "input[name*='[name]'][value=?][required]", "Jane"
    assert_select "li[data-form-member-card-target=number].is-hidden input[disabled]"

    get member_path(member)

    assert_response :success
    assert_select ".panel", text: /Cards/ do
      assert_select ".status-tag[data-status=expired]"
    end

    get members_path, params: { q: { with_member_card: card_type.id }, scope: :all }

    assert_response :success
    assert_select "select#q_with_member_card"
    assert_select "td a[href='#{member_path(member)}']"
    assert_select "td a[href='#{member_path(members(:john))}']", count: 0

    get members_path, params: { q: { with_member_card: other.id }, scope: :all }

    assert_response :success
    assert_select "td a[href='#{member_path(member)}']", count: 0
  end

  test "index filters members by balance amount" do
    login admins(:super)
    member = members(:john)
    other = members(:jane)
    member.invoices.update_all(state: "canceled")
    other.invoices.update_all(state: "canceled")
    member.payments.update_all(ignored_at: Time.current)
    other.payments.update_all(ignored_at: Time.current)
    create_payment(member: member, amount: 25, origin: "camt.054")

    get members_path(scope: :all)

    assert_response :success
    assert_select "option[value=balance_amount_gt]"
    assert_select "option[value=balance_amount_lt]"
    assert_select "option[value=balance_amount_eq]"

    get members_path(scope: :all, q: { balance_amount_gt: 0 })

    assert_response :success
    assert_select "td a[href='#{member_path(member)}']"
    assert_select "td a[href='#{member_path(other)}']", count: 0
  end

  test "index renders membership scopes, shop mode, and CSV" do
    login admins(:super)

    get members_path
    assert_response :success
    assert_select ".paginated-collection-footer a.export-link", text: "CSV" do |links|
      assert_select links.first, "svg.export-link-icon"
    end
    assert_select ".paginated-collection-footer a[href*='.xlsx']", count: 0
    assert_select ".download-hint", count: 0

    get members_path(scope: :waiting)
    assert_response :success

    org(member_form_mode: "shop")
    get members_path
    assert_response :success

    get members_path(format: :csv)
    assert_response :success
    assert response.body.b.start_with?("\xEF\xBB\xBF".b)
  end

  test "filtered empty index uses the same empty state as a blank page" do
    login admins(:super)

    get members_path, params: { q: { name_cont: "zzzz-no-such-member" } }

    assert_response :success
    assert_select ".empty-state-title", text: /No Members found/
    assert_select ".empty-state-title.is-empty", count: 0
  end

  test "show displays unsubscribed badge for ManualSuppression without reactivate" do
    travel_to "2024-05-01"
    member = members(:john)
    suppression = suppress_email(member.emails_array.first,
      stream_id: "broadcast",
      reason: "ManualSuppression",
      origin: "Customer")
    login admins(:super)

    get member_path(member)

    assert_response :success
    assert_select "a[href=?]", "mailto:#{member.emails_array.first}"
    assert_select ".status-tag[data-status=manual_suppression]",
      text: "Unsubscribed since 1 May 2024"
    assert_select "form[action=?]", email_suppression_path(suppression), false
  end

  test "show member space lists last member login and excludes admin session" do
    travel_to "2024-05-01 10:00"
    member = members(:john)
    Session.create!(
      member: member,
      email: member.emails_array.first,
      remote_addr: "127.0.0.1",
      user_agent: "Test Browser",
      last_used_at: 2.hours.ago)
    Session.create!(
      member: member,
      admin: admins(:super),
      email: admins(:super).email,
      remote_addr: "127.0.0.1",
      user_agent: "Test Browser",
      last_used_at: Time.current)
    login admins(:super)

    get member_path(member)

    assert_response :success
    assert_select "td", text: I18n.l(2.hours.ago, format: :medium)
  end

  test "show member invoices panel labels the paid over total column" do
    member = members(:john)
    login admins(:super)

    get member_path(member)

    assert_response :success
    assert_select "th", text: I18n.t("active_admin.resource.show.paid_over_total", locale: admins(:super).language)
  end

  test "show still offers reactivate for a hard bounce" do
    member = members(:john)
    suppression = suppress_email(member.emails_array.first)
    login admins(:super)

    get member_path(member)

    assert_response :success
    assert_select "s", text: member.emails_array.first
    assert_select ".status-tag", text: /hard bounce/i
    assert_select "form[action=?]", email_suppression_path(suppression)
    assert_select ".status-tag[data-status=manual_suppression]", false
  end

  test "show hides membership request panel for support-only pending member" do
    member = members(:mary)
    member.update!(
      state: "pending",
      validated_at: nil,
      annual_fee: 30,
      waiting_basket_size_id: 0,
      waiting_depot: nil,
      waiting_delivery_cycle: nil,
      waiting_basket_price_extra: nil,
      waiting_activity_participations_demanded_annually: nil,
      waiting_billing_year_division: nil)

    login admins(:super)
    get member_path(member)

    assert_response :success
    assert_select "tr[data-row='basket_size']", false
  end

  test "edit waiting member keeps annually 0 as an override" do
    travel_to "2024-05-01"
    login admins(:super)

    get edit_member_path(members(:aria))

    assert_response :success
    assert_select "#member_waiting_activity_participations_demanded_annually[value='0']"
    assert_select "#member_waiting_activity_participations_demanded_annually[placeholder='2']"
    assert_select "#member_waiting_activity_participations_demanded[disabled]"
  end

  test "activity participations preview for waiting members uses the start date period" do
    travel_to "2024-05-01"
    login admins(:super)

    get activity_participations_preview_members_path, params: {
      member: {
        waiting_basket_size_id: basket_sizes(:medium).id,
        waiting_depot_id: depots(:farm).id,
        waiting_delivery_cycle_id: delivery_cycles(:mondays).id,
        waiting_membership_started_on: "2024-05-06",
        waiting_activity_participations_demanded_annually: 4
      }
    }

    assert_response :success
    assert_select "turbo-frame#membership-activity-participations [data-default-annually='2'][data-demanded]"
  end

  test "edit waiting member shows billed extra formula when dynamic pricing is on" do
    travel_to "2024-05-01"
    org(basket_price_extra_dynamic_pricing: "{{ extra | times: 2 }}")
    login admins(:super)

    get edit_member_path(members(:aria))

    assert_response :success
    extra = css_select("#member_waiting_basket_price_extra").first
    assert extra
    assert_equal "0.0", extra["value"].to_s
    assert_select "#member_waiting_calculated_price_extra[disabled]"
    assert_select "turbo-frame#membership-basket-price-extra"
  end

  test "edit waiting member has no extra formula when dynamic pricing is off" do
    travel_to "2024-05-01"
    login admins(:super)

    get edit_member_path(members(:aria))

    assert_response :success
    assert_select "#member_waiting_basket_price_extra"
    assert_select "#member_waiting_calculated_price_extra", false
    assert_select "turbo-frame#membership-basket-price-extra", false
  end

  test "basket price extra preview for waiting members uses size and complements" do
    travel_to "2024-05-01"
    org(basket_price_extra_dynamic_pricing: <<-LIQUID)
      {% assign price = basket_size_price | plus: complements_price %}
      {{ price | times: extra }}
    LIQUID
    login admins(:super)

    get basket_price_extra_preview_members_path, params: {
      member: {
        waiting_basket_size_id: basket_sizes(:medium).id,
        waiting_basket_price_extra: 2,
        members_basket_complements_attributes: {
          "0" => { basket_complement_id: basket_complements(:bread).id, quantity: 1 }
        }
      }
    }

    assert_response :success
    assert_select "turbo-frame#membership-basket-price-extra [data-billed-extra='#{ApplicationController.helpers.cur((20 + 4) * 2)}']"
  end

  test "show disables validation when direct membership has no upcoming delivery" do
    travel_to "2026-01-01"
    org(features: Current.org.features - [ :waiting_list ])
    member = members(:aria)
    member.update!(state: "pending", validated_at: nil)

    login admins(:super)
    get member_path(member)

    assert_response :success
    assert_select "p", text: "Validation cannot create a membership because the selected delivery cycle has no upcoming delivery."
    assert_select "details.waiting-price-estimate", count: 0
    assert_select "button[disabled]", text: /Validate/
  end

  test "show displays collapsed estimated membership price and breakdown for pending member" do
    travel_to "2024-05-01"
    org(
      features: (Current.org.features - [ :waiting_list ]) | %i[activity basket_price_extra price_reductions],
      recurring_billing_wday: nil,
      activity_price: 50)
    depots(:farm).update!(price: 2)
    delivery_cycles(:thursdays).update!(price: 1)
    reduction = PriceReduction.create!(names: { "en" => "Solidarity" }, percentage: 10)
    promotion = Promotion.create!(name: "Welcome", amount: 10)
    member = members(:aria)
    member.update!(
      state: "pending",
      validated_at: nil,
      waiting_depot: depots(:farm),
      waiting_delivery_cycle: delivery_cycles(:thursdays),
      waiting_basket_price_extra: 3,
      waiting_activity_participations_demanded_annually: 0,
      waiting_price_reduction: reduction,
      waiting_promotion: promotion,
      members_basket_complements_attributes: {
        "0" => { basket_complement_id: bread_id, quantity: 1 }
      })
    expected = member.waiting_membership_preview

    login admins(:super)
    get member_path(member)

    assert_response :success
    assert_select "details.waiting-price-estimate:not([open])" do
      assert_select "summary .waiting-price-estimate-label", text: "Estimated total"
      assert_select "summary .waiting-price-estimate-amount",
        text: ApplicationController.helpers.cur(expected.price)
      assert_select ".waiting-price-estimate-breakdown.full-table .attributes-table" do
        assert_select "tr", text: /Baskets/
        assert_select "tr", text: /Complement/
        assert_select "tr", text: /Depot/
        assert_select "tr", text: /Deliveries/
        assert_select "tr", text: /Solidarity/
        assert_select "tr a[href='#{promotion_path(promotion)}']", text: promotion.public_name
        assert_select "tr.row-rule", text: /Total/
      end
    end
  end

  test "show displays estimated membership price for waiting member" do
    travel_to "2024-05-01"
    member = members(:aria)
    expected = member.waiting_membership_preview

    login admins(:super)
    get member_path(member)

    assert_response :success
    assert_select "p.waiting-notice", text: /Activation will create a membership starting on/
    assert_select "p.waiting-notice svg.waiting-notice-icon", count: 0
    assert_select "details.waiting-price-estimate:not([open]) summary .waiting-price-estimate-amount",
      text: ApplicationController.helpers.cur(expected.price)
  end

  test "show hides estimated membership price for salary basket member or zero deliverable baskets" do
    travel_to "2024-05-01"
    org(features: Current.org.features - [ :waiting_list ])
    member = members(:aria)
    member.update!(state: "pending", validated_at: nil, salary_basket: true)

    login admins(:super)
    get member_path(member)

    assert_response :success
    assert_select "details.waiting-price-estimate", count: 0

    member.update!(salary_basket: false)
    member.waiting_basket_size.update!(first_cweek: 1, last_cweek: 10)
    get member_path(member)

    assert_response :success
    assert_select "details.waiting-price-estimate", count: 0
  end

  test "become member creates an admin-originated member session" do
    admin = admins(:super)
    member = members(:john)

    login admin

    assert_difference "Session.count" do
      post become_member_path(member)
    end

    session = Session.order(:id).last
    assert_equal admin, session.admin
    assert_equal member, session.member
    assert_redirected_to %r{\Ahttp://members\.acme\.test/sessions/}
  end

  test "become member accepts a same-origin fetch site on https" do
    admin = admins(:super)
    member = members(:john)

    login admin
    https!

    assert_difference "Session.count" do
      post become_member_path(member), headers: { "Sec-Fetch-Site" => "same-origin" }
    end

    assert_redirected_to %r{\Ahttps://members\.acme\.test/sessions/}
  end

  test "become member returns the members url as json" do
    admin = admins(:super)
    member = members(:john)

    login admin

    assert_difference "Session.count" do
      post become_member_path(member), headers: { "Accept" => "application/json" }
    end

    assert_response :success
    assert_match %r{\Ahttp://members\.acme\.test/sessions/}, response.parsed_body["url"]
  end

  test "become member succeeds when the admin email is outbound suppressed" do
    admin = admins(:super)
    member = members(:john)

    login admin
    suppress_email(admin.email)

    assert_difference "Session.count" do
      post become_member_path(member)
    end

    session = Session.order(:id).last
    assert session.admin_originated?
    assert_equal admin, session.admin
    assert_equal member, session.member
    assert_redirected_to %r{\Ahttp://members\.acme\.test/sessions/}
  end

  test "show disables activation but not deactivation when the fiscal year already has a membership" do
    travel_to "2024-05-01"
    member = members(:aria)
    membership = past_same_year_membership!(member)
    login admins(:super)

    get member_path(member)

    assert_response :success
    assert_select "p.waiting-notice.is-alert svg.waiting-notice-icon"
    assert_select "p.waiting-notice.is-alert a[href='#{membership_path(membership)}']"
    assert_select "button[disabled]", text: /Activate/
    assert_select "button:not([disabled])", text: /Activate/, count: 0
    assert_select "button:not([disabled])", text: /Deactivate/
  end

  test "show keeps activation when the existing membership is another fiscal year" do
    travel_to "2024-05-01"
    member = members(:aria)
    past_same_year_membership!(member, started_on: Date.new(2023, 4, 3), ended_on: Date.new(2023, 6, 5))
    login admins(:super)

    get member_path(member)

    assert_response :success
    assert_select "button:not([disabled])", text: /Activate/
    assert_select "button:not([disabled])", text: /Deactivate/
  end

  test "deactivate drops a waiting member whose fiscal year already has a membership" do
    travel_to "2024-05-01"
    member = members(:aria)
    past_same_year_membership!(member)
    login admins(:super)

    post deactivate_member_path(member)

    assert_redirected_to member_path(member)
    member.reload
    assert member.inactive?
    assert_nil member.waiting_basket_size_id
    assert_equal 1, member.memberships.count
  end

  test "show offers reject instead of deactivate or delete for a pending shop-depot re-registration" do
    travel_to "2024-05-01"
    org(features: Current.org.features | [ :shop ])
    member = members(:mary)
    member.update!(
      shop_depot: depots(:farm),
      shop_delivery_cycle: delivery_cycles(:mondays))
    assert MemberRegistration.new(member, {
      waiting_basket_size_id: basket_sizes(:small).id,
      waiting_depot_id: depots(:bakery).id,
      waiting_delivery_cycle_id: delivery_cycles(:thursdays).id,
      waiting_billing_year_division: 1
    }).save

    login admins(:super)
    get member_path(member)

    assert_response :success
    assert_select "form[action=?] button", validate_member_path(member)
    assert_select "form[action=?] button", reject_member_path(member)
    assert_select "form[action=?]", deactivate_member_path(member), count: 0
    assert_select "form[action=?] input[name=_method][value=delete]", member_path(member), count: 0

    post reject_member_path(member)

    assert_redirected_to member_path(member)
    member.reload
    assert member.active?
    assert_equal depots(:farm).id, member.shop_depot_id
    assert_equal delivery_cycles(:mondays).id, member.shop_delivery_cycle_id
    assert_nil member.waiting_basket_size_id
    assert_nil member.waiting_depot_id
  end

  test "show keeps delete for a brand-new pending signup" do
    travel_to "2024-05-01"
    member = create_member(
      state: "pending",
      waiting_basket_size: basket_sizes(:small),
      waiting_depot: depots(:farm))

    login admins(:super)
    get member_path(member)

    assert_response :success
    assert_select "form[action=?] button", validate_member_path(member)
    assert_select "form[action=?] button", deactivate_member_path(member)
    assert_select "form[action=?] input[name=_method][value=delete]", member_path(member)
    assert_select "form[action=?]", reject_member_path(member), count: 0

    assert_difference "Member.count", -1 do
      delete member_path(member)
    end
  end

  test "show disables validation when a direct start would collide with the fiscal year" do
    travel_to "2024-05-01"
    member = members(:aria)
    membership = past_same_year_membership!(member)
    member.update!(state: "pending", validated_at: nil, waiting_membership_started_on: Date.new(2024, 5, 6))
    login admins(:super)

    get member_path(member)

    assert_response :success
    assert_select "p.waiting-notice.is-alert svg.waiting-notice-icon"
    assert_select "p.waiting-notice.is-alert a[href='#{membership_path(membership)}']"
    assert_select "button[disabled]", text: /Validate/
  end

  test "show keeps waiting-list validation when no direct start date is set" do
    travel_to "2024-05-01"
    member = members(:aria)
    past_same_year_membership!(member)
    member.update!(state: "pending", validated_at: nil)
    login admins(:super)

    get member_path(member)

    assert_response :success
    assert_select "p", text: "Validation will place this member on the waiting list."
    assert_select "details.waiting-price-estimate", count: 0
    assert_select "button:not([disabled])", text: /Validate/
  end

  test "show disables activation when waiting member has no upcoming delivery" do
    travel_to "2026-01-01"
    member = members(:aria)

    login admins(:super)
    get member_path(member)

    assert_response :success
    assert_select "p", text: "Activation cannot create a membership because the selected delivery cycle has no upcoming delivery."
    assert_select "button[disabled]", text: /Activate/
  end

  test "validate with direct membership redirects to created membership" do
    travel_to "2024-05-01"
    org(features: Current.org.features - [ :waiting_list ])
    member = members(:aria)
    member.update!(state: "pending", validated_at: nil)

    login admins(:super)

    assert_difference "Membership.count", 1 do
      post validate_member_path(member)
    end

    membership = member.reload.memberships.order(:id).last
    assert_redirected_to membership_path(membership)
  end

  test "validate uses direct membership start date saved from previous edit" do
    travel_to "2024-05-01"
    mail_templates(:member_validated).update!(active: true)
    mail_templates(:member_activated).update!(active: true)
    member = members(:aria)
    member.update!(state: "pending", validated_at: nil)

    login admins(:super)
    patch member_path(member), params: {
      member: { waiting_membership_started_on: "2024-05-20" }
    }

    assert_redirected_to member_path(member)
    assert_equal Date.new(2024, 5, 20), member.reload.waiting_membership_started_on

    assert_difference -> { member_mail_delivery_count("activated") }, 1 do
      assert_no_difference -> { member_mail_delivery_count("validated") } do
        assert_difference "Membership.count", 1 do
          post validate_member_path(member)
        end
      end
    end

    membership = member.reload.memberships.order(:id).last
    assert_equal Date.new(2024, 5, 20), membership.started_on
    assert_redirected_to membership_path(membership)
  end

  test "member period blank names the organization default and hides that period" do
    login admins(:super)
    locale = admins(:super).language
    Current.org.update!(shop_invoice_period: "month")

    get edit_member_path(members(:jane))

    assert_response :success
    label = I18n.t("shop.group_invoice.default",
      period: I18n.t("shop.group_invoice.periods.month", locale: locale),
      locale: locale)
    assert_select "#member_shop_invoice_period option[value='']", text: label
    assert_select "#member_shop_invoice_period option[value='month']", false
    assert_select "#member_shop_invoice_period option[value='quarter']"
  end

  test "a stored period that matches the organization stays selected" do
    login admins(:super)
    Current.org.update!(shop_invoice_period: "month")
    member = members(:jane)
    member.update!(shop_invoice_period: "month")

    get edit_member_path(member)

    assert_response :success
    assert_select "#member_shop_invoice_period option[selected][value='month']"

    patch member_path(member), params: { member: { shop_invoice_period: "month" } }

    assert_equal "month", member.reload.shop_invoice_period
  end

  test "stale waiting membership start date is hidden and treated as blank" do
    travel_to "2024-05-01"
    member = members(:aria)
    member.update_columns(
      state: "pending",
      validated_at: nil,
      waiting_membership_started_on: Date.new(2024, 4, 29))

    login admins(:super)
    get edit_member_path(member)

    assert_response :success
    assert_select "input[name='member[waiting_membership_started_on]']" do |inputs|
      assert inputs.first["value"].blank?
      assert_equal "2024-05-01", inputs.first["min"]
    end

    assert_no_difference "Membership.count" do
      post validate_member_path(member)
    end

    assert_redirected_to member_path(member)
    assert member.reload.waiting?
    assert_nil member[:waiting_membership_started_on]
  end

  test "activate uses direct membership start date saved on waiting member" do
    travel_to "2024-05-01"
    member = members(:aria)
    member.update!(waiting_membership_started_on: Date.new(2024, 5, 20))

    login admins(:super)

    assert_difference "Membership.count", 1 do
      post create_membership_member_path(member)
    end

    membership = member.reload.memberships.order(:id).last
    assert_equal Date.new(2024, 5, 20), membership.started_on
    assert_redirected_to membership_path(membership)
  end

  test "create with direct membership sends activated email only" do
    travel_to "2024-05-01"
    org(features: Current.org.features - [ :waiting_list ])
    mail_templates(:member_validated).update!(active: true)
    mail_templates(:member_activated).update!(active: true)
    login admins(:super)

    assert_difference -> { member_mail_delivery_count("activated") }, 1 do
      assert_no_difference -> { member_mail_delivery_count("validated") } do
        assert_difference "Membership.count", 1 do
          post members_path, params: {
            member: {
              name: "Direct Active",
              emails: "direct-active@example.com",
              phones: "+41 79 123 45 67",
              street: "Nowhere 1",
              zip: "1234",
              city: "City",
              country_code: "CH",
              waiting_membership_started_on: "2024-05-06",
              waiting_basket_size_id: basket_sizes(:small).id,
              waiting_depot_id: depots(:farm).id,
              waiting_delivery_cycle_id: delivery_cycles(:mondays).id,
              waiting_billing_year_division: 1,
              send_validation_email: "1"
            }
          }
        end
      end
    end

    member = Member.find_by!(emails: "direct-active@example.com")
    assert_redirected_to member_path(member)
    assert member.active?
    assert member.validated_at?
  end

  test "ultra admin sees tenants launcher in the user menu" do
    login admins(:ultra)

    get members_path

    assert_response :success
    assert_select "a.admin-menu-tenants[href=?]", "https://mc.csa-admin.test/", text: /Tenants/
  end

  test "non-ultra admin does not see tenants launcher in the user menu" do
    login admins(:super)

    get members_path

    assert_response :success
    assert_select "a.admin-menu-tenants[href=?]", "https://mc.csa-admin.test/", count: 0
  end

  test "admin can create, edit, and validate a member with a delivery cycle not linked to its depot" do
    travel_to "2024-05-01"
    depots(:farm).update!(delivery_cycles: [ delivery_cycles(:mondays) ])
    login admins(:super)

    assert_difference -> { Member.count }, 1 do
      post members_path, params: {
        member: {
          name: "Custom Cycle Member",
          emails: "custom-cycle@example.com",
          phones: "+41 79 123 45 67",
          street: "Nowhere 1",
          zip: "1234",
          city: "City",
          country_code: "CH",
          waiting_basket_size_id: basket_sizes(:small).id,
          waiting_depot_id: depots(:farm).id,
          waiting_delivery_cycle_id: delivery_cycles(:thursdays).id,
          waiting_billing_year_division: 1
        }
      }
    end

    member = Member.find_by!(emails: "custom-cycle@example.com")
    assert_redirected_to member_path(member)
    assert_equal depots(:farm).id, member.waiting_depot_id
    assert_equal delivery_cycles(:thursdays).id, member.waiting_delivery_cycle_id

    pending_member = members(:aria)
    pending_member.update_columns(state: "pending")
    patch member_path(pending_member), params: {
      member: {
        waiting_depot_id: depots(:farm).id,
        waiting_delivery_cycle_id: delivery_cycles(:thursdays).id
      }
    }

    assert_redirected_to member_path(pending_member)
    pending_member.reload
    assert_equal depots(:farm).id, pending_member.waiting_depot_id
    assert_equal delivery_cycles(:thursdays).id, pending_member.waiting_delivery_cycle_id

    post validate_member_path(pending_member)
    assert_redirected_to member_path(pending_member)
    assert pending_member.reload.waiting?
    assert_equal delivery_cycles(:thursdays).id, pending_member.waiting_delivery_cycle_id
  end

  test "active shop-depot member on waiting list appears in waiting tab, show panel, edit form, and activates into membership" do
    travel_to "2024-05-01"
    org(features: Current.org.features | [ :shop ])
    member = members(:mary)
    member.update!(shop_depot: depots(:farm))
    member.update_columns(activated_at: 2.months.ago)

    assert MemberRegistration.new(member, {
      waiting_basket_size_id: basket_sizes(:small).id,
      waiting_depot_id: depots(:bakery).id,
      waiting_delivery_cycle_id: delivery_cycles(:thursdays).id,
      waiting_billing_year_division: 1
    }).save
    member.reload

    login admins(:super)

    post validate_member_path(member)
    assert_redirected_to member_path(member)
    member.reload
    assert member.active?
    assert member.waiting_for_membership?

    # Appears in Waiting tab with waiting position #2 (after Aria)
    get members_path(scope: :waiting)
    assert_response :success
    assert_select "tr#member_#{member.id}" do
      assert_select "td", text: "2"
      assert_select "a[href='#{member_path(member)}']"
    end

    # Dashboard Waiting count includes them
    get root_path
    assert_response :success
    assert_select "a[href='#{members_path(scope: :waiting)}']", text: /2/

    # Show page displays Waiting Membership panel, position, estimated price, and Activate button
    get member_path(member)
    assert_response :success
    assert_select ".panel", text: /Membership \(waiting list\)/ do
      assert_select "tr[data-row='basket_size']", text: /Small/
      assert_select "tr[data-row='waiting_started_at']"
      assert_select "p.waiting-notice", text: /Activation will create a membership starting on/
      assert_select "details.waiting-price-estimate"
    end
    assert_select "form[action='#{create_membership_member_path(member)}'] button:not([disabled])", text: /Activate/

    # Edit form renders the waiting membership fieldset with activation hint
    get edit_member_path(member)
    assert_response :success
    assert_select "select#member_waiting_basket_size_id"
    assert_select "select#member_waiting_depot_id"
    assert_select "input#member_waiting_membership_started_on"

    # Activate button creates the membership and removes them from the waiting list
    assert_difference "Membership.count", 1 do
      post create_membership_member_path(member)
    end
    membership = member.reload.current_or_future_membership
    assert membership.present?
    assert_redirected_to membership_path(membership)
    assert member.active?
    assert_not member.waiting_for_membership?
    assert_not_includes Member.waiting, member
  end

  test "admin show, edit, activity preview, and activation handle waiting_basket_quantity" do
    travel_to "2024-05-01"
    org(member_form_basket_quantity: true, features: Current.org.features | [ :activity ])
    member = members(:aria)
    member.update!(waiting_basket_quantity: 3)
    login admins(:super)

    get member_path(member)
    assert_response :success
    assert_select "tr[data-row='basket_size']", text: /3x Medium/
    assert_select "details.waiting-price-estimate .waiting-price-estimate-amount",
      text: /#{Regexp.escape(member.waiting_membership_preview.price.to_i.to_s)}/

    get edit_member_path(member)
    assert_response :success
    assert_select "input#member_waiting_basket_quantity[value='3']"

    get activity_participations_preview_members_path, params: {
      member: {
        waiting_basket_size_id: basket_sizes(:medium).id,
        waiting_basket_quantity: 3,
        waiting_depot_id: depots(:farm).id,
        waiting_delivery_cycle_id: delivery_cycles(:mondays).id
      }
    }
    assert_response :success
    expected_default = basket_sizes(:medium).activity_participations_demanded_annually * 3
    assert_select "[data-default-annually='#{expected_default}']"

    patch member_path(member), params: {
      member: { waiting_basket_quantity: 12 }
    }
    assert_redirected_to member_path(member)
    assert_equal 12, member.reload.waiting_basket_quantity

    assert_difference "Membership.count", 1 do
      post create_membership_member_path(member)
    end
    membership = member.reload.current_or_future_membership
    assert_equal 12, membership.basket_quantity
    assert_nil member.waiting_basket_quantity
  end

  private

  def past_same_year_membership!(member, started_on: Date.new(2024, 4, 1), ended_on: Date.new(2024, 4, 28))
    membership = create_membership(
      member: member,
      basket_size: basket_sizes(:medium),
      depot: depots(:farm),
      delivery_cycle: delivery_cycles(:mondays),
      started_on: started_on,
      ended_on: ended_on)
    member.update_columns(
      state: member.state,
      waiting_started_at: Time.current,
      waiting_basket_size_id: basket_sizes(:medium).id,
      waiting_depot_id: depots(:farm).id,
      waiting_delivery_cycle_id: delivery_cycles(:mondays).id,
      waiting_billing_year_division: 1)
    member.reload
    membership
  end
end
