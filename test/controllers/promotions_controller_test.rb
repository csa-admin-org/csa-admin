# frozen_string_literal: true

require "test_helper"

class PromotionsControllerTest < ActionDispatch::IntegrationTest
  setup do
    travel_to "2026-06-01"
    host! "admin.acme.test"
  end

  def login(admin)
    session = Session.create!(
      admin_email: admin.email,
      remote_addr: "127.0.0.1",
      user_agent: "Test Browser")
    get "/sessions/#{session.generate_token_for(:redeem)}"
  end

  test "index links to a prefilled duplicate promotion" do
    promotion = Promotion.create!(name: "Summer", amount: 20)
    login admins(:super)

    get promotions_path

    assert_response :success
    href = new_promotion_path(promotion_id: promotion.id)
    title = I18n.t("active_admin.resource.index.duplicate")
    assert_select "a[href='#{href}'][title='#{title}']"
  end

  test "index hides duplicate link when admin cannot create promotions" do
    promotion = Promotion.create!(name: "Summer", amount: 20)
    permission = Permission.create!(name: "Read-only")
    admin = admins(:ultra)
    admin.update!(permission: permission)
    login admin

    get promotions_path

    assert_response :success
    assert_select "a[href='#{new_promotion_path(promotion_id: promotion.id)}']", count: 0
  end

  test "new form copies an active promotion with public and admin names" do
    org(trial_baskets_count: 4)
    source = Promotion.create!(
      public_name_en: "Summer",
      admin_name_en: "Summer campaign",
      ends_on: "2026-07-01",
      amount: 25,
      max_uses_mode: "unique",
      commitment_required: true)
    login admins(:super)

    get new_promotion_path(promotion_id: source.id)

    assert_response :success
    assert_select "input[name='promotion[public_name_en]'][value='Summer']"
    assert_select "input[name='promotion[admin_name_en]'][value='Summer campaign']"
    assert_select "input[name='promotion[ends_on]'][value='2026-07-01']"
    assert_select "input[name='promotion[amount]'][value='25.0']"
    assert_select "input[name='promotion[max_uses_mode]'][value='unique'][checked]"
    assert_select "input[name='promotion[commitment_required]'][checked]"
  end

  test "new form keeps admin name blank when source has no separate public name" do
    source = Promotion.create!(name: "Summer", amount: 20)
    login admins(:super)

    get new_promotion_path(promotion_id: source.id)

    assert_response :success
    assert_select "input[name='promotion[public_name_en]'][value='Summer']"
    admin_name_input = css_select("input[name='promotion[admin_name_en]']").first
    assert_nil admin_name_input["value"]
  end

  test "new form drops ended dates and duplicates archived promotions as active" do
    source = travel_to("2026-05-01") do
      Promotion.create!(name: "Spring", ends_on: "2026-05-15", amount: 15)
    end
    login admins(:super)

    get new_promotion_path(promotion_id: source.id)

    assert_response :success
    ends_on_input = css_select("input[name='promotion[ends_on]']").first
    assert_nil ends_on_input["value"]

    source.archive!
    get new_promotion_path(promotion_id: source.id, scope: :archived)
    assert_response :success
    assert_select "input[name='promotion[public_name_en]'][value='Spring']"

    assert_difference -> { Promotion.count }, 1 do
      post promotions_path, params: {
        promotion: {
          public_name_en: "Spring 2",
          admin_name_en: "",
          amount: "15",
          max_uses_mode: "unlimited"
        }
      }
    end
    created = Promotion.order(:id).last
    assert_equal "active", created.state
    assert_not_equal source.code, created.code
  end
end
