# frozen_string_literal: true

require "test_helper"
require "active_storage/service/tenant_s3_service"

class ActiveStorage::Service::TenantS3ServiceTest < ActiveSupport::TestCase
  setup do
    @service = ActiveStorage::Service::TenantS3Service.new(
      bucket: "csa-admin-storage",
      region: "auto",
      access_key_id: "test-key",
      secret_access_key: "test-secret")
  end

  test "prefixes object key with current tenant" do
    object = @service.send(:object_for, "abcdef123456")

    assert_equal "acme/abcdef123456", object.key
  end

  test "raises when accessed outside a tenant" do
    Tenant.disconnect

    error = assert_raises(ArgumentError) do
      @service.send(:object_for, "abcdef123456")
    end
    assert_match "outside a tenant", error.message
  end

  test "raises when tenant is blank" do
    with_tenant("") do
      error = assert_raises(ArgumentError) do
        @service.send(:object_for, "abcdef123456")
      end
      assert_match "outside a tenant", error.message
    end
  end
end
