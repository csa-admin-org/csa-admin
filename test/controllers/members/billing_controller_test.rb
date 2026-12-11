# frozen_string_literal: true

require "test_helper"

class Members::BillingControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "members.acme.test"
    travel_to "2024-05-01"
    Current.reset
  end

  test "complements price change is not printed as the baskets price change" do
    membership = memberships(:jane)
    membership.update!(
      baskets_annual_price_change: -33,
      basket_complements_annual_price_change: 5)
    sign_in(membership.member)

    get members_billing_path

    assert_response :success
    complements = css_select("li.price-line").find { |line|
      line.text.include?("Adjustment of the price of supplements")
    }
    baskets = css_select("li.price-line").find { |line|
      line.text.include?("Adjustment of the price of baskets")
    }

    assert complements, "expected a complements adjustment line"
    assert_equal "5.00", complements.at_css(".price-value").text.squish
    assert_equal "-33.00", baskets.at_css(".price-value").text.squish
  end
end
