# frozen_string_literal: true

require "test_helper"
require "active_storage/service/tenant_disk_service"

class ActiveStorage::Service::TenantDiskServiceTest < ActiveSupport::TestCase
  setup do
    @service = ActiveStorage::Service::TenantDiskService.new(root: "/tmp/csa-admin-storage")
  end

  test "prefixes disk path with current tenant" do
    assert_equal File.join(@service.root, "acme/ab/cd/abcdef123456"), @service.path_for("abcdef123456")
  end

  test "raises ArgumentError when accessed outside a tenant" do
    Tenant.disconnect

    error = assert_raises(ArgumentError) do
      @service.path_for("abcdef123456")
    end
    assert_match "outside a tenant", error.message
  end

  test "raises ArgumentError when tenant is blank" do
    with_tenant("") do
      error = assert_raises(ArgumentError) do
        @service.path_for("abcdef123456")
      end
      assert_match "outside a tenant", error.message
    end
  end
end
