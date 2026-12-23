# frozen_string_literal: true

ActiveSupport.on_load(:active_storage_base_job) do
  include TenantContext
end
