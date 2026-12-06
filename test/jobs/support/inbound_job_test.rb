# frozen_string_literal: true

require "test_helper"

class Support::InboundJobTest < ActiveJob::TestCase
  test "performs enqueued job from outside a tenant and switches to recipient tenant" do
    ticket = Support::Ticket.create!(
      priority: :normal, subject: "Help", content: "Opening", admin: admins(:external))
    payload = {
      "To" => ticket.inbound_email,
      "From" => admins(:external).email,
      "TextBody" => "Queued from webhook",
      "MessageID" => "inbound-queued",
      "Headers" => [ { "Name" => "Message-ID", "Value" => "<inbound-queued@mail>" } ]
    }

    before_count = Support::Message.count

    Tenant.disconnect
    assert Tenant.outside?

    perform_enqueued_jobs do
      Support::InboundJob.perform_later(payload)
    end

    assert_equal "acme", Tenant.current
    Tenant.disconnect
    Tenant.connect("acme")
    assert_equal before_count + 1, Support::Message.count
    assert_equal "Queued from webhook", ticket.messages.order(:id).last.body
  ensure
    Tenant.disconnect unless Tenant.outside?
    Tenant.connect("acme")
  end

  test "resolves ToFull and OriginalRecipient and switches to non-default tenant" do
    seen = []

    Tenant.disconnect
    Support::Ticket.stub(:ingest_inbound, ->(payload, address) {
      seen << [ Tenant.current, address.tenant, address.token, payload["TextBody"] ]
    }) do
      Support::InboundJob.perform_now(
        "ToFull" => [ { "Email" => "ticket-deadbeef-beta@support.csa-admin.org" } ],
        "TextBody" => "Via ToFull")
      Tenant.disconnect

      Support::InboundJob.perform_now(
        "OriginalRecipient" => "ticket-beta@support.csa-admin.org",
        "To" => "other@example.com",
        "TextBody" => "Via OriginalRecipient")
    end

    assert_equal [
      [ "beta", "beta", "deadbeef", "Via ToFull" ],
      [ "beta", "beta", nil, "Via OriginalRecipient" ]
    ], seen
  ensure
    Tenant.disconnect unless Tenant.outside?
    Tenant.connect("acme")
  end

  test "skips demo tenants without switching or ingesting" do
    ingested = false

    Tenant.stub(:exists?, ->(name) { name.to_s == "demo-en" }) do
      Support::Ticket.stub(:ingest_inbound, ->(*) { ingested = true }) do
        Support::InboundJob.perform_now(
          "To" => "ticket-demo-en@support.csa-admin.org",
          "From" => Admin.ultra_email,
          "TextBody" => "Demo mail")
      end
    end

    assert_not ingested
  end

  test "raises for an unrecognized recipient" do
    assert_no_difference [ "Support::Ticket.count", "Support::Message.count" ] do
      error = assert_raises Support::Inbound::UnrecognizedAddress do
        Support::InboundJob.perform_now(
          "To" => "noreply@example.com",
          "From" => admins(:external).email,
          "TextBody" => "Hello",
          "MessageID" => "inbound-unrecognized")
      end
      assert_includes error.message, "example.com"
    end
  end

  test "does not discard inbound policy errors" do
    discarded = Support::InboundJob.rescue_handlers.filter_map { |klass, _|
      name = klass.to_s
      name if name.start_with?("Support::Inbound")
    }

    assert_empty discarded
  end
end
