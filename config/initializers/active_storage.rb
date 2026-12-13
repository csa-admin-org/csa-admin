# frozen_string_literal: true

# Zeitwerk on_load runs after the job class finishes defining.
# ActiveSupport.on_load(:active_job) fires while ActiveStorage::BaseJob's class
# header is still evaluating, before the constant exists.
Rails.autoloaders.each do |loader|
  loader.on_load("ActiveStorage::BaseJob") do |klass, _path|
    klass.retry_on Aws::S3::Errors::InternalError
    klass.discard_on ActiveJob::DeserializationError::RecordNotFound
  end
end
