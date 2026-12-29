# frozen_string_literal: true

require "test_helper"

class LogosControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "admin.acme.test"
  end

  test "redirects attached logo to storage service" do
    attach_logo

    downloads = []
    subscriber = ActiveSupport::Notifications.subscribe("service_download.active_storage") do
      downloads << true
    end

    begin
      get logo_path("acme")
    ensure
      ActiveSupport::Notifications.unsubscribe(subscriber)
    end

    assert_redirected_to %r{\Ahttp://admin\.acme\.test/rails/active_storage/disk/}
    assert_empty downloads
    assert_equal "no-cache", response.headers["Cache-Control"]
    cache_duration = ActiveStorage.service_urls_expire_in - 1.minute
    assert_equal "public, max-age=#{cache_duration.to_i}, must-revalidate",
      response.headers["Cloudflare-CDN-Cache-Control"]
  end

  test "serves bundled logo when tenant has no logo" do
    Current.org.logo.purge

    get logo_path("acme")

    assert_response :success
    assert_equal "image/png", response.media_type
    assert_equal Rails.root.join("app/assets/images/logo.png").binread, response.body
  end

  test "does not keep an app host that collides with another tenant" do
    attach_logo
    Tenant.disconnect
    host! "csa-admin.test"
    original = Tenant.method(:find_by)

    Tenant.stub(:find_by, ->(host:) {
      host == "csa-admin.test" ? "demo-en" : original.call(host: host)
    }) do
      get logo_path("acme")
    end

    assert_redirected_to %r{\Ahttps://admin\.acme\.test/rails/active_storage/disk/}
  end

  test "serves a tenant logo from the local app apex" do
    attach_logo
    Tenant.disconnect
    host! "csa-admin.test"

    get logo_path("acme")

    assert_redirected_to %r{\Ahttps://admin\.acme\.test/rails/active_storage/disk/}
  end

  test "serves a tenant logo from the cdn host" do
    attach_logo
    Tenant.disconnect
    host! "cdn.csa-admin.test"

    get logo_path("acme")

    assert_redirected_to %r{\Ahttps://admin\.acme\.test/rails/active_storage/disk/}
  end

  test "returns not found for unknown tenant" do
    get logo_path("unknown")

    assert_response :not_found
  end

  test "does not switch tenant when already on the requested tenant host" do
    attach_logo
    Tenant.disconnect
    host! "admin.acme.test"
    original = Tenant.method(:switch)

    Tenant.stub(:switch, ->(tenant, &block) {
      original.call(tenant) do
        ActiveRecord::Base.prohibit_shard_swapping(true, &block)
      end
    }) do
      get logo_path("acme")
    end

    assert_redirected_to %r{\Ahttp://admin\.acme\.test/rails/active_storage/disk/}
  end

  test "returns not found when requesting another tenant logo from a tenant host" do
    Tenant.disconnect
    host! "admin.acme.test"

    get logo_path("beta")

    assert_response :not_found
  end

  private

  def attach_logo
    blob = ActiveStorage::Blob.create_and_upload!(
      io: file_fixture("logo-valid.png").open,
      filename: "logo.png",
      content_type: "image/png")
    Current.org.logo.attach(blob)
    Current.org.save!
  end
end
