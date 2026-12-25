# frozen_string_literal: true

require "test_helper"

class TenantTest < ActiveSupport::TestCase
  test "find_by host" do
    assert_equal "acme", Tenant.find_by(host: "admin.acme.test")
    assert_equal "acme", Tenant.find_by(host: "admin.acme.localhost")
    assert_equal "acme", Tenant.find_by(host: "foo.acme.test")
    assert_equal "beta", Tenant.find_by(host: "admin.beta.test")
    assert_nil Tenant.find_by(host: "admin.unknown.test")
    assert_nil Tenant.find_by(host: "localhost")
  end

  test "admin and members hosts" do
    assert_equal "acme", Tenant.current
    assert_equal "admin.acme.test", Tenant.admin_host
    assert_equal "members.acme.test", Tenant.members_host
    assert_equal "acme.test", Tenant.domain
    assert_equal %w[admin.acme.test members.acme.test], Tenant.hostnames
  end

  test "config_each sets current without requiring a tenant database" do
    seen = []

    Tenant.disconnect
    Tenant.config_each(%w[acme beta]) do |tenant|
      seen << [ tenant, Tenant.current, Tenant.admin_host ]
    end

    assert_nil Tenant.current
    assert_equal [
      [ "acme", "acme", "admin.acme.test" ],
      [ "beta", "beta", "admin.beta.test" ]
    ], seen
  ensure
    Tenant.connect("acme")
  end

  test "inside? / outside?" do
    assert_equal "acme", Tenant.current
    assert Tenant.inside?
    assert_not Tenant.outside?
  end

  test "exists?" do
    assert Tenant.exists?("acme")
    assert Tenant.exists?("beta")
    assert_not Tenant.exists?("unknown")
  end

  test "configured? ignores ENV TENANT" do
    with_env("TENANT" => "unknown") do
      assert_not Tenant.exists?("unknown")
      assert_not Tenant.configured?("unknown")
      assert Tenant.configured?("acme")
      assert_not Tenant.exists?("acme")
    end
  end

  test "all is every configured tenant when TENANT is unset" do
    with_env("TENANT" => nil) do
      assert_equal %w[acme beta], Tenant.all
    end
  end

  test "all is only the known names in TENANT" do
    with_env("TENANT" => "beta") do
      assert_equal %w[beta], Tenant.all
    end
  end

  test "all is empty when TENANT is a typo" do
    with_env("TENANT" => "acmee") do
      assert_empty Tenant.all
    end
  end

  test "all is empty when TENANT is only an unknown name" do
    with_env("TENANT" => "retired") do
      assert_empty Tenant.all
    end
  end

  test "all keeps known TENANT names and drops unknown ones" do
    with_env("TENANT" => "retired,beta,acmee") do
      assert_equal %w[beta], Tenant.all
    end
  end

  test "database_names ignores TENANT outside development" do
    with_env("TENANT" => "retired") do
      assert_empty Tenant.all
      assert_equal %w[acme beta], Tenant.database_names
    end
  end

  test "database_names in development limits to known TENANT names" do
    with_rails_env("development") do
      with_env("TENANT" => "acme,retired") do
        assert_equal %w[acme], Tenant.database_names
        assert_equal %w[acme], Tenant.all
      end
    end
  end

  test "database_names in development keeps configured tenants when TENANT is unknown" do
    with_rails_env("development") do
      with_env("TENANT" => "retired") do
        assert_empty Tenant.all
        assert_equal %w[acme beta], Tenant.database_names
      end
    end
  end

  test "require_match! raises when TENANT matches nothing" do
    with_env("TENANT" => "retired") do
      error = assert_raises(RuntimeError) { Tenant.require_match! }
      assert_equal "No configured tenant matches TENANT=retired", error.message
    end

    with_env("TENANT" => "acme") { Tenant.require_match! }
    with_env("TENANT" => nil) { Tenant.require_match! }
  end

  test "configured_domain reads tenant config" do
    assert_equal "acme.test", Tenant.configured_domain("acme")
    assert_nil Tenant.configured_domain("unknown")
  end

  test "domain_shared? detects another tenant on the same domain" do
    config = {
      "acme" => { "admin_host" => "admin.shared.test" },
      "beta" => { "admin_host" => "other.shared.test" },
      "gamma" => { "admin_host" => "admin.gamma.test" }
    }

    Tenant.stub(:config, config) do
      assert Tenant.domain_shared?("shared.test", except: "acme")
      assert_not Tenant.domain_shared?("gamma.test", except: "gamma")
    end
  end

  test "find_with_aliases" do
    assert_equal "acme", Tenant.find_with_aliases("ac")
  end

  test "local_url_options keep hosts outside development" do
    assert_equal(
      { protocol: "https", host: "members.acme.test" },
      Tenant.local_url_options("members.acme.test"))
  end

  test "local_url_options nest tenant hosts under DEV_ORIGIN in development" do
    with_rails_env("development") do
      with_env("DEV_ORIGIN" => "https://fix.csa-admin.dev.thibaud.gg") do
        assert_equal(
          { protocol: "https", host: "membres.example.fix.csa-admin.dev.thibaud.gg" },
          Tenant.local_url_options("membres.example.ch", port: 443))
        assert_equal "https://membres.example.fix.csa-admin.dev.thibaud.gg",
          Tenant.local_url("membres.example.ch")
      end
      with_env("DEV_ORIGIN" => "https://csa-admin.dev.thibaud.gg:8443") do
        assert_equal "https://membres.example.csa-admin.dev.thibaud.gg:8443",
          Tenant.local_url("membres.example.ch")
      end
    end
  end

  test "find_by matches tenant hosts nested under DEV_ORIGIN" do
    config = {
      "acme" => { "admin_host" => "admin.acme.ch", "members_host" => "membres.acme.ch" },
      "demo" => { "admin_host" => "admin.csa-admin.org", "members_host" => "members.csa-admin.org" }
    }

    with_rails_env("development") do
      with_env("DEV_ORIGIN" => "https://fix.csa-admin.dev.thibaud.gg") do
        Tenant.stub(:config, config) do
          Tenant.instance_variable_set(:@hosts, nil)
          assert_equal "acme", Tenant.find_by(host: "admin.acme.fix.csa-admin.dev.thibaud.gg")
          assert_equal "acme", Tenant.find_by(host: "membres.acme.fix.csa-admin.dev.thibaud.gg")
          assert_equal "demo", Tenant.find_by(host: "admin.csa-admin.fix.csa-admin.dev.thibaud.gg")
          assert_nil Tenant.find_by(host: "admin.other.fix.csa-admin.dev.thibaud.gg")
        end
      end
    end
  ensure
    Tenant.instance_variable_set(:@hosts, nil)
  end

  test "dev_origin is ignored outside development" do
    with_env("DEV_ORIGIN" => "https://fix.csa-admin.dev.thibaud.gg") do
      assert_nil Tenant.dev_origin
    end
  end

  test "local_url_options use plain localhost without DEV_ORIGIN" do
    with_rails_env("development") do
      with_env("PORT" => "3001") do
        assert_equal(
          { protocol: "http", host: "membres.example.localhost", port: "3001" },
          Tenant.local_url_options("membres.example.ch"))
        assert_equal "http://membres.example.localhost:3001",
          Tenant.local_url("membres.example.ch")
        assert_equal(
          { protocol: "http", host: "membres.example.localhost", port: 54321 },
          Tenant.local_url_options("membres.example.ch", port: 54321))
        assert_equal "http://membres.example.localhost:54321",
          Tenant.local_url("membres.example.ch", port: 54321)
      end
    end
  end

  test "launcher_tenants builds config-only portal urls" do
    entry = Tenant.launcher_tenant("acme")

    assert_equal "acme", entry[:name]
    assert_equal "production", entry[:state]
    assert_includes entry[:aliases], "ac"
    assert_equal "https://admin.acme.test", entry[:admin_url]
    assert_equal "https://members.acme.test", entry[:members_url]
    assert_equal "https://cdn.csa-admin.org/logos/acme", entry[:logo_url]
    assert_equal %w[acme beta], Tenant.launcher_tenants.map { |t| t[:name] }
  end

  test "launcher_tenant uses explicit port for localhost portal urls" do
    with_rails_env("development") do
      with_env("PORT" => "3000") do
        entry = Tenant.launcher_tenant("acme", port: 54321)

        assert_equal "http://admin.acme.localhost:54321", entry[:admin_url]
        assert_equal "http://members.acme.localhost:54321", entry[:members_url]
      end
    end
  end

  test "demo_admin_hosts maps seeded languages and ignores TENANT" do
    config = {
      "demo-de" => { "admin_host" => "admin.solawi-admin.org" },
      "demo-fr" => { "admin_host" => "admin.acp-admin.ch" },
      "demo-en" => { "admin_host" => "admin.csa-admin.org" },
      "demo-it" => { "admin_host" => "admin.example.test" },
      "acme" => { "admin_host" => "admin.acme.test" }
    }

    with_env("TENANT" => "acme") do
      Tenant.stub(:config, config) do
        assert_equal(
          {
            "en" => "admin.csa-admin.org",
            "fr" => "admin.acp-admin.ch",
            "de" => "admin.solawi-admin.org"
          },
          Tenant.demo_admin_hosts)
      end
    end
  end

  test "demo_admin_hosts drops a language with no host" do
    config = {
      "demo-en" => { "admin_host" => "admin.csa-admin.org" },
      "demo-fr" => {},
      "demo-de" => { "admin_host" => nil }
    }

    Tenant.stub(:config, config) do
      assert_equal({ "en" => "admin.csa-admin.org" }, Tenant.demo_admin_hosts)
    end
  end

  test "connect to unknown tenant" do
    assert_equal "acme", Tenant.current
    assert_raises RuntimeError, match: /Unknown tenant 'unknown'/ do
      Tenant.switch("unknown") { }
    end
  end
end
