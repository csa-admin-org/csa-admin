# frozen_string_literal: true

require "active_storage/service/disk_service"

module ActiveStorage
  class Service::TenantDiskService < Service::DiskService
    def path_for(key)
      tenant = Tenant.current.presence || raise(ArgumentError, "Cannot access tenant storage outside a tenant")
      File.join root, tenant, folder_for(key), key
    end
  end
end
