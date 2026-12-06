# frozen_string_literal: true

require "test_helper"

class Postmark::WebhooksControllerControllerTest < ActionDispatch::IntegrationTest
  def request(token: nil, params: {})
    token ||= Postmark.webhook_token
    authorization = ActionController::HttpAuthentication::Token.encode_credentials(token)

    headers = {
      "ACCEPT" => "application/json",
      "AUTHORIZATION" => authorization
    }
    host! "admin.acme.test"
    post "/postmark/webhooks", headers: headers, params: params
  end

  test "require valid token" do
    request(token: "not-the-good-one")
    assert_response :unauthorized
  end

  test "webhook url stays on the admin host" do
    assert_equal "https://admin.acme.test/postmark/webhooks",
      Postmark.webhook_url
  end

  test "enqueues handler job for broadcast delivery webhook" do
    json = JSON.parse(<<~JSON_STRING)
      {
        "MessageID": "883953f4-6105-42a2-a16a-77a8eac79483",
        "Recipient": "john@doe.com",
        "DeliveredAt": "2024-05-05T16:33:54.9070259Z",
        "Details": "Test delivery webhook details",
        "Tag": "newsletter-1",
        "ServerID": 23,
        "Metadata": {
          "a_key": "a_value",
          "b_key": "b_value"
        },
        "RecordType": "Delivery",
        "MessageStream": "broadcast"
      }
    JSON_STRING

    expected_args = {
      record_type: "Delivery",
      message_stream: "broadcast",
      message_id: "883953f4-6105-42a2-a16a-77a8eac79483",
      recipient: "john@doe.com",
      tag: "newsletter-1",
      delivered_at: "2024-05-05T16:33:54.9070259Z",
      details: "Test delivery webhook details"
    }

    assert_enqueued_with(
      job: Postmark::WebhookHandlerJob,
      args: ->(args) { args.first == expected_args }
    ) do
      request(params: json)
    end
    assert_response :success
  end

  test "enqueues handler job for broadcast bounce webhook" do
    json = JSON.parse(<<~JSON_STRING)
      {
        "RecordType": "Bounce",
        "MessageStream": "broadcast",
        "ID": 4323372036854775807,
        "Type": "HardBounce",
        "TypeCode": 1,
        "Name": "Hard bounce",
        "Tag": "newsletter-1",
        "MessageID": "883953f4-6105-42a2-a16a-77a8eac79483",
        "Metadata": {
          "a_key": "a_value",
          "b_key": "b_value"
        },
        "ServerID": 23,
        "Description": "The server was unable to deliver your message (ex: unknown user, mailbox not found).",
        "Details": "Test bounce details",
        "Email": "john@doe.com",
        "From": "sender@example.com",
        "BouncedAt": "2019-11-05T16:33:54.9070259Z",
        "DumpAvailable": true,
        "Inactive": true,
        "CanActivate": true,
        "Subject": "Test subject",
        "Content": "<Full dump of bounce>"
      }
    JSON_STRING

    expected_args = {
      record_type: "Bounce",
      message_stream: "broadcast",
      message_id: "883953f4-6105-42a2-a16a-77a8eac79483",
      email: "john@doe.com",
      tag: "newsletter-1",
      bounced_at: "2019-11-05T16:33:54.9070259Z",
      type: "HardBounce",
      type_code: "1",
      description: "The server was unable to deliver your message (ex: unknown user, mailbox not found).",
      details: "Test bounce details"
    }

    assert_enqueued_with(
      job: Postmark::WebhookHandlerJob,
      args: ->(args) { args.first == expected_args }
    ) do
      request(params: json)
    end
    assert_response :success
  end

  test "enqueues handler job for outbound delivery webhook" do
    json = JSON.parse(<<~JSON_STRING)
      {
        "MessageID": "outbound-msg-001",
        "Recipient": "john@doe.com",
        "DeliveredAt": "2024-06-10T10:00:00.0000000Z",
        "Details": "Outbound delivery details",
        "Tag": "invoice-created",
        "ServerID": 23,
        "RecordType": "Delivery",
        "MessageStream": "outbound"
      }
    JSON_STRING

    expected_args = {
      record_type: "Delivery",
      message_stream: "outbound",
      message_id: "outbound-msg-001",
      recipient: "john@doe.com",
      tag: "invoice-created",
      delivered_at: "2024-06-10T10:00:00.0000000Z",
      details: "Outbound delivery details"
    }

    assert_enqueued_with(
      job: Postmark::WebhookHandlerJob,
      args: ->(args) { args.first == expected_args }
    ) do
      request(params: json)
    end
    assert_response :success
  end

  test "enqueues handler job for outbound bounce webhook" do
    json = JSON.parse(<<~JSON_STRING)
      {
        "RecordType": "Bounce",
        "MessageStream": "outbound",
        "Type": "HardBounce",
        "TypeCode": 1,
        "Tag": "member-validated",
        "MessageID": "outbound-msg-002",
        "Description": "Unknown user",
        "Details": "Outbound bounce details",
        "Email": "john@doe.com",
        "BouncedAt": "2024-06-10T10:05:00.0000000Z"
      }
    JSON_STRING

    expected_args = {
      record_type: "Bounce",
      message_stream: "outbound",
      message_id: "outbound-msg-002",
      email: "john@doe.com",
      tag: "member-validated",
      bounced_at: "2024-06-10T10:05:00.0000000Z",
      type: "HardBounce",
      type_code: "1",
      description: "Unknown user",
      details: "Outbound bounce details"
    }

    assert_enqueued_with(
      job: Postmark::WebhookHandlerJob,
      args: ->(args) { args.first == expected_args }
    ) do
      request(params: json)
    end
    assert_response :success
  end

  test "unsupported record type returns 200 without processing" do
    json = JSON.parse(<<~JSON_STRING)
      {
        "RecordType": "Open",
        "MessageStream": "outbound",
        "MessageID": "ignored-msg"
      }
    JSON_STRING

    assert_no_enqueued_jobs(only: Postmark::WebhookHandlerJob) do
      request(params: json)
      assert_response :success
    end
  end

  test "unsupported message stream returns 200 without processing" do
    json = JSON.parse(<<~JSON_STRING)
      {
        "RecordType": "Delivery",
        "MessageStream": "inbound",
        "MessageID": "ignored-msg"
      }
    JSON_STRING

    assert_no_enqueued_jobs(only: Postmark::WebhookHandlerJob) do
      request(params: json)
      assert_response :success
    end
  end
end
