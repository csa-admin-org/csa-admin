# frozen_string_literal: true

require "test_helper"
require "minitest/mock"
require "rake"

class CapRakeTest < ActiveSupport::TestCase
  setup do
    Rails.application.load_tasks unless Rake::Task.task_defined?("cap:setup")
    %w[cap:setup cap:pin_sha256 cap:rotate_secrets].each do |name|
      Rake::Task[name].reenable
    end
  end

  test "cap:setup skips a tenant that already has a key unless FORCE is set" do
    org(cap_site_key: "existing-key")
    fake_client = Object.new
    fake_client.define_singleton_method(:create_key) { |**| flunk "should not create duplicate key without FORCE" }

    out, = with_env("FORCE" => nil, "TENANT" => "acme") do
      Cap::Client.stub(:new, fake_client) do
        Tenant.stub(:switch_each, ->(&block) { block.call("acme") }) do
          capture_io { Rake::Task["cap:setup"].invoke }
        end
      end
    end

    assert_includes out, "acme already has a Cap key"
  end

  test "cap:pin_sha256 dry-runs unless CONFIRM is exact 1" do
    pinned = []
    fake_client = Object.new
    fake_client.define_singleton_method(:keys) { [ { "siteKey" => "k1" } ] }
    fake_client.define_singleton_method(:key) { |_| { "key" => { "name" => "acme", "siteKey" => "k1", "config" => {} } } }
    fake_client.define_singleton_method(:pin_sha256) { |site_key| pinned << site_key }

    %w[true yes].each do |value|
      Rake::Task["cap:pin_sha256"].reenable
      out, = with_env("CONFIRM" => value) do
        Cap::Client.stub(:new, fake_client) do
          capture_io { Rake::Task["cap:pin_sha256"].invoke }
        end
      end

      assert_empty pinned
      assert_includes out, "dry-run pin acme k1"
    end

    Rake::Task["cap:pin_sha256"].reenable
    with_env("CONFIRM" => "1") do
      Cap::Client.stub(:new, fake_client) do
        capture_io { Rake::Task["cap:pin_sha256"].invoke }
      end
    end

    assert_equal [ "k1" ], pinned
  end

  test "cap:pin_sha256 aborts without writing when a key stores another protocol" do
    fake_client = Object.new
    fake_client.define_singleton_method(:keys) { [ { "siteKey" => "k1" } ] }
    fake_client.define_singleton_method(:key) { |_| { "key" => { "name" => "acme", "siteKey" => "k1", "config" => { "protocol" => "hashwx" } } } }
    fake_client.define_singleton_method(:pin_sha256) { |_| flunk "must not write when blocked" }

    with_env("CONFIRM" => "1") do
      Cap::Client.stub(:new, fake_client) do
        assert_raises(SystemExit) { capture_io { Rake::Task["cap:pin_sha256"].invoke } }
      end
    end
  end

  test "cap:rotate_secrets dry-runs unless CONFIRM is exact 1" do
    org(cap_site_key: "k1", cap_secret_key: "old-secret")
    rotated = []
    fake_client = Object.new
    fake_client.define_singleton_method(:keys) { [ { "siteKey" => "k1", "name" => "acme", "secretOutdated" => true } ] }
    fake_client.define_singleton_method(:rotate_secret) do |site_key|
      rotated << site_key
      { "secretKey" => "new-secret" }
    end

    out, = with_env("CONFIRM" => "true", "TENANT" => "acme") do
      Cap::Client.stub(:new, fake_client) do
        Tenant.stub(:switch_each, ->(&block) { block.call("acme") }) do
          capture_io { Rake::Task["cap:rotate_secrets"].invoke }
        end
      end
    end

    assert_empty rotated
    assert_includes out, "dry-run acme: rotate k1"
    assert_equal "old-secret", Current.org.reload.cap_secret_key

    Rake::Task["cap:rotate_secrets"].reenable
    with_env("CONFIRM" => "1", "TENANT" => "acme") do
      Cap::Client.stub(:new, fake_client) do
        Tenant.stub(:switch_each, ->(&block) { block.call("acme") }) do
          capture_io { Rake::Task["cap:rotate_secrets"].invoke }
        end
      end
    end

    assert_equal [ "k1" ], rotated
    assert_equal "new-secret", Current.org.reload.cap_secret_key
  end
end
