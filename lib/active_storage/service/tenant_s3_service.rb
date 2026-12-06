# frozen_string_literal: true

require "active_storage/service/s3_service"

module ActiveStorage
  class Service::TenantS3Service < Service::S3Service
    private

    def object_for(key)
      tenant = Tenant.current.presence || raise(ArgumentError, "Cannot access tenant storage outside a tenant")
      super [ tenant, key ].join("/")
    end
  end
end
