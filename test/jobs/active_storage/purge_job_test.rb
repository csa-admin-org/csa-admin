# frozen_string_literal: true

require "test_helper"

class ActiveStorage::PurgeJobTest < ActiveJob::TestCase
  test "discards a purge whose blob was already deleted without reporting" do
    blob = ActiveStorage::Blob.create_and_upload!(
      io: StringIO.new("pdf"),
      filename: "document.pdf",
      content_type: "application/pdf")
    key = blob.key

    ActiveStorage::PurgeJob.perform_later(blob)
    ActiveStorage::Blob.where(id: blob.id).delete_all

    reported_errors = []
    discarded_errors = []
    error_subscriber = Struct.new(:errors) {
      def report(error, **) = errors << error
    }.new(reported_errors)
    discard_callback = ->(*, payload) { discarded_errors << payload[:error] }

    Rails.error.subscribe(error_subscriber)
    begin
      ActiveSupport::Notifications.subscribed(discard_callback, "discard.active_job") do
        assert_nothing_raised do
          perform_enqueued_jobs only: ActiveStorage::PurgeJob
        end
      end
    ensure
      Rails.error.unsubscribe(error_subscriber)
    end

    assert_nil ActiveStorage::Blob.find_by(id: blob.id)
    assert blob.service.exist?(key)
    assert_equal [ "ActiveStorage::PurgeJob" ], performed_jobs.map { |job| job["job_class"] }
    assert_no_enqueued_jobs only: ActiveStorage::PurgeJob
    assert_empty reported_errors
    assert_equal [ ActiveJob::DeserializationError::RecordNotFound ], discarded_errors.map(&:class)
    assert_includes Appsignal.config[:ignore_errors], discarded_errors.first.class.name
  end
end
