# frozen_string_literal: true

require "test_helper"

class Billing::EBICS::TransientDownloadFailureTest < ActiveSupport::TestCase
  test "retries unparseable responses, bank outages, and transport failures" do
    transient = [
      technical(Billing::EBICS::BtfClient::InvalidResponseError.new("Invalid EBICS H005 response")),
      response_error("061099"),
      response_error("091119"),
      Net::OpenTimeout.new("execution expired"),
      Net::ReadTimeout.new("execution expired"),
      EOFError.new("end of file"),
      Errno::ECONNRESET.new,
      Errno::ECONNREFUSED.new,
      SocketError.new("getaddrinfo"),
      http_error("503")
    ]
    transient << Socket::ResolutionError.new("getaddrinfo") if defined?(Socket::ResolutionError)

    transient.each do |error|
      assert Billing::EBICS::TransientDownloadFailure.transient?(error),
        "expected #{error.class} to be transient"
    end
  end

  test "does not retry authorisation, signature, configuration, or processing failures" do
    immediate = [
      client_error("090003"),
      client_error("091002"),
      client_error("091003"),
      client_error("091004"),
      response_error("061001"),
      response_error("061002"),
      response_error("061101"),
      technical(Billing::EBICS::BtfClient::VerificationError.new("Invalid EBICS response signature")),
      Billing::EBICS::UnsupportedOperation.new("missing BTF settings"),
      Billing::EBICS::NoDownloadDataAvailable.new(StandardError.new("none")),
      RuntimeError.new("camt"),
      http_error("404")
    ]

    immediate.each do |error|
      assert_not Billing::EBICS::TransientDownloadFailure.transient?(error),
        "expected #{error.class} to fail immediately"
    end
  end

  private

  def technical(error)
    Billing::EBICS::TechnicalError.new(error)
  end

  def response_error(code)
    technical(Billing::EBICS::BtfClient::ResponseError.new(ebics_response(code)))
  end

  def client_error(code)
    Billing::EBICS::ClientError.new(
      Billing::EBICS::BtfClient::ResponseError.new(ebics_response(code)))
  end

  def ebics_response(code)
    Struct.new(:return_code).new(code)
  end

  def http_error(code)
    response = Struct.new(:code, :body).new(code, "")
    Billing::EBICS::Btf::Transport::HTTPError.new(response)
  end
end
