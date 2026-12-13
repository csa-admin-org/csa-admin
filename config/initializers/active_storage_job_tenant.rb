# frozen_string_literal: true

# See config/initializers/active_storage.rb.
Rails.autoloaders.each do |loader|
  loader.on_load("ActiveStorage::BaseJob") do |klass, _path|
    klass.include(TenantContext)
  end
end
