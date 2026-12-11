# frozen_string_literal: true

require "net/http"
require "openssl"
require "socket"

module Billing
  class EBICS
    # Bank-side payment-download failures worth retrying before the connection
    # is marked errored. The list is an allowlist: authentication, authorisation,
    # signature, configuration, and payment-processing failures fail immediately.
    class TransientDownloadFailure
      # These leave BtfClient as themselves. TechnicalError/ClientError wrap the
      # EBICS response errors instead.
      NETWORK_ERRORS = [
        EOFError,
        Errno::ECONNRESET,
        Errno::ECONNREFUSED,
        Errno::EHOSTUNREACH,
        Errno::ENETUNREACH,
        Errno::EPIPE,
        Errno::ETIMEDOUT,
        Net::OpenTimeout,
        Net::ReadTimeout,
        OpenSSL::SSL::SSLError,
        SocketError
      ].freeze

      # EBICS 3.0 Annex 1. 061099 is the bank's internal error. 091119 means too
      # many parallel transactions and clears on its own. Class 09 subscriber,
      # authorisation, and key codes are not here, nor are 061001/061002.
      RETURN_CODES = %w[061099 091119].freeze

      BANK_ERRORS = [
        ClientError,
        Btf::Transport::HTTPError,
        *NETWORK_ERRORS
      ].freeze

      def self.transient?(error)
        new(error).transient?
      end

      def initialize(error)
        @error = error
      end

      def transient?
        case cause
        when BtfClient::InvalidResponseError
          true
        when BtfClient::ResponseError
          RETURN_CODES.include?(cause.response.return_code.to_s)
        when Btf::Transport::HTTPError
          cause.server_error?
        else
          NETWORK_ERRORS.any? { |error_class| cause.is_a?(error_class) }
        end
      end

      private

      attr_reader :error

      def cause
        current = error
        3.times do
          return current unless current.is_a?(ClientError)

          current = current.original_error
        end
        current
      end
    end
  end
end
