# frozen_string_literal: true

module Billing
  class EBICS
    class ClientError < StandardError
      attr_reader :original_error

      def initialize(original_error)
        @original_error = original_error
        super(original_error.message)
      end
    end

    NoDownloadDataAvailable = Class.new(ClientError)
    TechnicalError = Class.new(ClientError)
    UnsupportedOperation = Class.new(StandardError)
    MaintenanceError = Class.new(StandardError)
    # Raised when a scheduled download should be retried before it is recorded.
    TransientPaymentDownloadError = Class.new(StandardError)

    # Initial attempt plus this many hourly retries. Attempt 3 is the last one.
    TRANSIENT_DOWNLOAD_RETRIES = 3
    TRANSIENT_DOWNLOAD_RETRY_WAIT = 1.hour

    GET_PAYMENTS_FROM = 1.month

    attr_reader :credentials, :operation_config

    def initialize(credentials = {}, settings: {}, ebics_client: nil, bank_connection: nil)
      @credentials = Credentials.new(credentials)
      @operation_config = OperationConfig.new(settings)
      @ebics_client = ebics_client
      @bank_connection = bank_connection
    end

    def process_payments!(download_attempt: nil)
      return unless Rails.env.production?
      if @bank_connection&.ebics_payment_download_missing?
        @bank_connection.ensure_no_data_warning_notified!
        return
      end

      operation = payment_download_operation
      process_btf_payments!(operation, download_attempt:)
    rescue UnsupportedOperation => e
      report_configuration_error(e, operation: nil, operation_kind: "payment_download")
      raise if download_attempt.nil?
    rescue MaintenanceError
      Billing::PaymentsProcessor.new([]).process!
    end

    def sepa_direct_debit_upload(document)
      operation = operation_config.sepa_direct_debit_upload
      @bank_connection&.mark_upload_attempted!(operation: operation)

      result = ebics_client(operation).upload(operation, document: document)
      @bank_connection&.mark_upload_succeeded!(operation: operation, order_id: upload_order_id(result))
      result
    rescue UnsupportedOperation => e
      report_configuration_error(e, operation: operation, operation_kind: "sepa_direct_debit_upload")
      raise
    rescue => e
      @bank_connection&.mark_error!(e, operation: operation, operation_kind: "sepa_direct_debit_upload")
      raise
    end

    def sepa_direct_debit_schema
      operation_config.sepa_direct_debit_upload_schema
    end

    private

    def payment_download_operation
      return operation_config.payment_download unless @bank_connection&.ebics?

      OperationConfig.new(@bank_connection.ebics_payment_download_settings).payment_download
    end

    def process_btf_payments!(operation, download_attempt:)
      files_count = nil
      @bank_connection&.mark_import_attempted!(operation: operation)

      result = ebics_client(operation).download_and_process(operation, from: payments_from, to: payments_to) do |files|
        files_count = files.size
        Billing::PaymentsProcessor
          .new(CamtFile.new(files).payments_data, raise_on_error: true)
          .process!
      end
      @bank_connection&.mark_import_succeeded!(operation: operation, files_count: files_count)
      result
    rescue NoDownloadDataAvailable => e
      @bank_connection&.mark_no_data!(operation: operation)
      notify(:ebics_no_data_available, e.original_error)
      Billing::PaymentsProcessor.new([]).process!
    rescue *TransientDownloadFailure::BANK_ERRORS => e
      handle_bank_download_failure(e, operation, download_attempt)
    rescue => e
      @bank_connection&.mark_error!(e, operation: operation, operation_kind: "payment_download")
      raise
    end

    def payments_from
      GET_PAYMENTS_FROM.ago.to_date.to_s
    end

    def payments_to
      Date.current.to_s
    end

    def ebics_client(_operation)
      @ebics_client || btf_client
    end

    def btf_client
      @btf_client ||= BtfClient.new(
        credentials,
        context: safe_context)
    end

    def upload_order_id(result)
      result.is_a?(Array) ? result.second : result
    end

    def notify(name, error)
      Rails.event.notify(name,
        **safe_context(
          **SafeContext.error_summary(error).except("error_message").symbolize_keys).symbolize_keys)
    end

    def handle_bank_download_failure(error, operation, download_attempt)
      if retry_transient_download?(error, download_attempt)
        raise TransientPaymentDownloadError
      end

      recorded = error.is_a?(TechnicalError) ? error.original_error : error
      @bank_connection&.mark_error!(recorded, operation: operation, operation_kind: "payment_download")
      if error.is_a?(TechnicalError)
        notify(:ebics_technical_error, error.original_error)
        report_download_failure(error, operation)
      elsif download_attempt.is_a?(Integer)
        report_download_failure(recorded, operation)
      end
      if error.is_a?(TechnicalError) || download_attempt.is_a?(Integer)
        raise MaintenanceError, "EBICS technical error occurred"
      end

      raise error
    end

    def retry_transient_download?(error, download_attempt)
      download_attempt.is_a?(Integer) &&
        download_attempt >= 0 &&
        download_attempt < TRANSIENT_DOWNLOAD_RETRIES &&
        TransientDownloadFailure.transient?(error)
    end

    def report_download_failure(error, operation)
      reported = error.is_a?(ClientError) ? error.original_error : error
      error_summary = SafeContext.error_summary(reported, operation_kind: "payment_download").except("error_message")
      Rails.error.report(reported,
        context: safe_context(
          operation: operation,
          operation_kind: "payment_download",
          **error_summary.symbolize_keys))
    end

    def report_configuration_error(error, operation:, operation_kind:)
      @bank_connection&.mark_error!(error, operation: operation, operation_kind: operation_kind)
      error_summary = SafeContext.error_summary(error, operation_kind: operation_kind).except("error_message")
      Rails.error.report(error,
        context: safe_context(
          operation: operation,
          operation_kind: operation_kind,
          **error_summary.symbolize_keys))
    end

    def safe_context(operation: nil, **context)
      SafeContext.build(
        connection: @bank_connection,
        operation: operation,
        **context)
    end
  end
end
