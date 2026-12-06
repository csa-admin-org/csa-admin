# frozen_string_literal: true

require "test_helper"

class Query::WalkTest < ActiveSupport::TestCase
  test "slugs filters allowed tenants and intersects wanted list" do
    wildcard = Query::Token.new(name: "bot", secret: "s", tenants: "*")
    limited = Query::Token.new(name: "bot", secret: "s", tenants: [ "acme" ])

    assert_equal %w[acme beta], Query::Walk.slugs(token: wildcard)
    assert_equal %w[beta], Query::Walk.slugs(token: wildcard, tenants: "beta, unknown")
    assert_equal %w[acme], Query::Walk.slugs(token: limited, tenants: "acme,beta")

    Tenant.stub(:all, %w[acme beta demo-en]) do
      assert_equal %w[acme beta], Query::Walk.slugs(token: wildcard)
    end
  end

  test "each yields non-demo non-custom tenants inside readonly mode" do
    token = Query::Token.new(name: "bot", secret: "s", tenants: "*")
    previous = Tenant.current
    Tenant.disconnect

    visited = []
    Query::Walk.each(token: token) do |slug|
      visited << slug
      connection = ActiveRecord::Base.lease_connection
      assert_equal 1, connection.select_value("PRAGMA query_only")
      assert_raises(ActiveRecord::ReadOnlyError) do
        connection.execute("UPDATE organizations SET name = 'hacked'")
      end
    end

    assert_equal %w[acme beta], visited
    assert_nil Tenant.current
  ensure
    Tenant.connect(previous) if previous
  end

  test "each skips demo and custom tenants" do
    token = Query::Token.new(name: "bot", secret: "s", tenants: "*")
    previous = Tenant.current
    Tenant.disconnect

    visited_demo = []
    Tenant.stub(:demo?, -> { Tenant.current == "beta" }) do
      Query::Walk.each(token: token) { |slug| visited_demo << slug }
    end
    assert_equal %w[acme], visited_demo

    visited_custom = []
    Tenant.stub(:custom?, -> { Tenant.current == "beta" }) do
      Query::Walk.each(token: token) { |slug| visited_custom << slug }
    end
    assert_equal %w[acme], visited_custom
  ensure
    Tenant.connect(previous) if previous
  end

  test "each restores PRAGMA query_only and clears tenant when block raises" do
    token = Query::Token.new(name: "bot", secret: "s", tenants: "*")
    previous = Tenant.current
    Tenant.disconnect

    assert_raises(RuntimeError) do
      Query::Walk.each(token: token) do |slug|
        raise "boom on #{slug}"
      end
    end

    assert_nil Tenant.current
    Tenant.connect("acme")
    assert_equal 0, ActiveRecord::Base.lease_connection.select_value("PRAGMA query_only")
  ensure
    Tenant.disconnect
    Tenant.connect(previous) if previous
  end
end
