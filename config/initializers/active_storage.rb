# frozen_string_literal: true

ActiveSupport.on_load(:active_storage_base_job) do
  retry_on Aws::S3::Errors::InternalError
  discard_on ActiveJob::DeserializationError::RecordNotFound
end
