# frozen_string_literal: true

require "net/http"

module Scheduled
  class BillingPaymentsProcessorJob < BaseJob
    # Timeouts from the EBICS download are retried hourly below and are not
    # re-raised, so they do not also match this retry_on. Timeouts that still
    # escape retrieve_and_process! keep this shorter retry.
    # Must stay on the subclass: ActiveJob matches retry_on last-defined-first, so
    # this wins over BaseJob's retry_on Exception (short polynomial backoff).
    retry_on Net::OpenTimeout, Net::ReadTimeout, wait: 20.minutes, attempts: 5 do |_job, _error|
      # The next daily import will retrieve any payments missed during the outage.
    end

    # perform rescues this and enqueues the hourly retry. Discard is the backstop
    # so BaseJob's retry_on Exception cannot multiply those attempts.
    discard_on Billing::EBICS::TransientPaymentDownloadError

    def perform(download_attempt: 0, import_on: nil)
      attempt = Integer(download_attempt)
      return if stale_download_retry?(attempt, import_on)

      Billing::PaymentsProcessor.retrieve_and_process!(download_attempt: attempt)
    rescue Billing::EBICS::TransientPaymentDownloadError
      enqueue_download_retry(attempt, import_on)
    end

    private

    def stale_download_retry?(attempt, import_on)
      return false if attempt.zero?
      return true if attempt > Billing::EBICS::TRANSIENT_DOWNLOAD_RETRIES

      stale_import_on?(import_on)
    end

    def stale_import_on?(import_on)
      return false if import_on.blank?

      Date.iso8601(import_on.to_s) != Date.current
    rescue ArgumentError
      true
    end

    def enqueue_download_retry(attempt, import_on)
      return if attempt >= Billing::EBICS::TRANSIENT_DOWNLOAD_RETRIES

      self.class.set(wait: Billing::EBICS::TRANSIENT_DOWNLOAD_RETRY_WAIT).perform_later(
        download_attempt: attempt + 1,
        import_on: import_on.presence || Date.current.iso8601)
    end
  end
end
