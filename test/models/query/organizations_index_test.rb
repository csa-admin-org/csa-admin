# frozen_string_literal: true

require "test_helper"

class Query::OrganizationsIndexTest < ActiveSupport::TestCase
  test "rejects encrypted columns" do
    token = Query::Token.new(name: "bot", secret: "s", tenants: "*")

    error = assert_raises(Query::Error) {
      Query::OrganizationsIndex.run(token: token, attributes: "api_token")
    }
    assert_match "unknown attribute", error.message
  end

  test "skips custom tenants" do
    token = Query::Token.new(name: "bot", secret: "s", tenants: "*")
    previous = Tenant.current
    Tenant.disconnect
    Tenant.stub(:custom?, -> { Tenant.current == "beta" }) do
      result = Query::OrganizationsIndex.run(token: token, attributes: "name")
      tenants = result[:organizations].map { |row| row["tenant"] }
      assert_includes tenants, "acme"
      refute_includes tenants, "beta"
    end
  ensure
    Tenant.connect(previous) if previous
  end

  test "serializes decimal attributes without trailing zeros" do
    org(annual_fee: 30.00, vat_membership_rate: 2.50, vat_shop_rate: 2.55)
    token = Query::Token.new(name: "bot", secret: "s", tenants: %w[acme])
    previous = Tenant.current
    Tenant.disconnect

    result = Query::OrganizationsIndex.run(
      token: token,
      attributes: "annual_fee,vat_membership_rate,vat_shop_rate",
      tenants: "acme")
    row = result[:organizations].sole

    assert_equal "30", row["annual_fee"]
    assert_equal "2.5", row["vat_membership_rate"]
    assert_equal "2.55", row["vat_shop_rate"]
  ensure
    Tenant.connect(previous) if previous
  end
end
