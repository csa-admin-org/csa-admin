# frozen_string_literal: true

require "test_helper"

class MessageSerializerFallbackTest < ActiveSupport::TestCase
  FakeLocation = Data.define(:path, :base_label)

  test "reports legacy Rails 7.0 Marshal Action Text attachable SGID without leaking payload" do
    sgid = legacy_global_id_verifier.generate(
      "gid://csa-admin/ActiveStorage::Blob/999999",
      purpose: ActionText::Attachable::LOCATOR_NAME
    )

    calls = capture_counters do
      ActionText::Attachable.from_attachable_sgids([ sgid ])
    end

    assert_equal 1, calls.size
    name, value, tags = calls.first
    assert_equal "message_serializer_fallback", name
    assert_equal 1, value
    assert_equal({
      serializer: "json_allow_marshal",
      fallback: "marshal",
      purpose: "action_text_attachable",
      tenant: "acme"
    }, tags)
    assert_not_includes tags.values.join(" "), "999999"
    assert_not_includes tags.values.join(" "), "gid://"
  end

  test "reports legacy Rails 7.0 Marshal Action Text missing attachable SGID" do
    sgid = legacy_global_id_verifier.generate(
      "gid://csa-admin/ActiveStorage::Blob/999999",
      purpose: ActionText::Attachable::LOCATOR_NAME
    )

    calls = capture_counters do
      ActionText::Attachables::MissingAttachable.new(sgid)
    end

    assert_equal 1, calls.size
    assert_equal "action_text_attachable", calls.first.last[:purpose]
  end

  test "reports legacy Rails 7.0 Marshal Active Storage blob signed_id" do
    signed_id = legacy_active_storage_verifier.generate(999_999, purpose: "blob_id")

    calls = capture_counters do
      ActiveStorage::Blob.find_signed(signed_id)
    end

    assert_equal 1, calls.size
    assert_equal({
      serializer: "json_allow_marshal",
      fallback: "marshal",
      purpose: "active_storage_blob",
      tenant: "acme"
    }, calls.first.last)
  end

  test "reports tenant-scoped Marshal Active Storage blob signed_id via ActiveRecord::SignedId" do
    signed_id = legacy_active_storage_verifier.generate(999_999, purpose: "acme/blob_id")

    calls = capture_counters do
      ActiveStorage::Blob.find_signed(signed_id)
    end

    assert_equal 1, calls.size
    assert_equal "active_storage_blob", calls.first.last[:purpose]
  end

  test "reports legacy Rails 7.0 Marshal Active Storage variation key" do
    variation_key = legacy_active_storage_verifier.generate(
      { resize_to_limit: [ 500, 500 ] },
      purpose: :variation
    )

    calls = capture_counters do
      ActiveStorage::Variation.decode(variation_key)
    end

    assert_equal 1, calls.size
    assert_equal({
      serializer: "json_allow_marshal",
      fallback: "marshal",
      purpose: "active_storage_variation",
      tenant: "acme"
    }, calls.first.last)
  end

  test "reports legacy Marshal SignedGlobalID outside Action Text" do
    sgid = legacy_global_id_verifier.generate("gid://csa-admin/Member/42", purpose: "default")

    calls = capture_counters do
      SignedGlobalID.parse(sgid)
    end

    assert_equal 1, calls.size
    assert_equal({
      serializer: "json_allow_marshal",
      fallback: "marshal",
      purpose: "signed_global_id",
      tenant: "acme"
    }, calls.first.last)
  end

  test "reports legacy Marshal ActiveRecord signed_id" do
    verifier = ActiveSupport::MessageVerifier.new(
      Rails.application.key_generator.generate_key("active_record/signed_id"),
      serializer: :marshal,
      force_legacy_metadata_serializer: true
    )
    signed_id = verifier.generate(999_999, purpose: "member")

    calls = capture_counters do
      Member.find_signed(signed_id)
    end

    assert_equal 1, calls.size
    assert_equal "active_record_signed_id", calls.first.last[:purpose]
  end

  test "reports legacy Marshal ActiveRecord token_for" do
    definition = Member.token_definitions.fetch(:calendar)
    verifier = ActiveSupport::MessageVerifier.new(
      Rails.application.key_generator.generate_key("active_record/token_for"),
      serializer: :marshal
    )
    token = verifier.generate([ 999_999, "acme" ], purpose: definition.full_purpose)

    calls = capture_counters do
      Member.find_by_token_for(:calendar, token)
    end

    assert_equal 1, calls.size
    assert_equal "active_record_token_for", calls.first.last[:purpose]
  end

  test "reports unknown purpose for unclassified verifier without leaking PII" do
    secret = "test-secret-key"
    marshal_verifier = ActiveSupport::MessageVerifier.new(secret, serializer: :marshal)
    json_verifier = ActiveSupport::MessageVerifier.new(secret, serializer: :json_allow_marshal)
    token = marshal_verifier.generate(
      { email: "member@example.com", iban: "CH9300762011623852957" },
      purpose: "acme/custom_purpose"
    )

    calls = capture_counters do
      with_tenant(nil) do
        json_verifier.verified(token, purpose: "acme/custom_purpose")
      end
    end

    assert_equal 1, calls.size
    tags = calls.first.last
    assert_equal({
      serializer: "json_allow_marshal",
      fallback: "marshal",
      purpose: "unknown",
      tenant: "none"
    }, tags)
    assert_not_includes tags.values.join(" "), "member@example.com"
    assert_not_includes tags.values.join(" "), "CH9300762011623852957"
    assert_not_includes tags.values.join(" "), "custom_purpose"
  end

  test "does not misclassify unclassified fallback when Cookies middleware is on the outer stack" do
    locations = [
      FakeLocation.new("/gems/appsignal/lib/appsignal/integrations/active_support_notifications.rb", "finish_with_state"),
      FakeLocation.new("/gems/activesupport/lib/active_support/messages/serializer_with_fallback.rb", "load"),
      FakeLocation.new("/app/app/controllers/foo_controller.rb", "show"),
      FakeLocation.new("/gems/actionpack/lib/action_dispatch/middleware/cookies.rb", "call")
    ]

    assert_equal "unknown", MessageSerializerFallback.classify_purpose(locations)
  end

  test "classifies Cookies parse when Cookies is the boundary frame" do
    locations = [
      FakeLocation.new("/gems/activesupport/lib/active_support/messages/serializer_with_fallback.rb", "load"),
      FakeLocation.new("/gems/actionpack/lib/action_dispatch/middleware/cookies.rb", "parse"),
      FakeLocation.new("/gems/actionpack/lib/action_dispatch/middleware/cookies.rb", "[]")
    ]

    assert_equal "cookies", MessageSerializerFallback.classify_purpose(locations)
  end

  test "skips AppSignal notifications wrapper frames and does not misclassify nested Action Text renders" do
    locations = [
      FakeLocation.new("/gems/appsignal/lib/appsignal/integrations/active_support_notifications.rb", "finish_with_values"),
      FakeLocation.new("/gems/activesupport/lib/active_support/notifications/instrumenter.rb", "instrument"),
      FakeLocation.new("/gems/appsignal/lib/appsignal/hooks/active_support_notifications.rb", "instrument"),
      FakeLocation.new("/gems/activesupport/lib/active_support/messages/serializer_with_fallback.rb", "load"),
      FakeLocation.new("/gems/activesupport/lib/active_support/message_verifier.rb", "verify"),
      FakeLocation.new("/gems/activestorage/app/models/active_storage/variation.rb", "decode"),
      FakeLocation.new("/gems/actiontext/lib/action_text/content.rb", "render_attachments")
    ]

    assert_equal "active_storage_variation", MessageSerializerFallback.classify_purpose(locations)
  end

  test "does not break verification when Appsignal raises" do
    secret = "test-secret-key"
    marshal_verifier = ActiveSupport::MessageVerifier.new(secret, serializer: :marshal)
    json_verifier = ActiveSupport::MessageVerifier.new(secret, serializer: :json_allow_marshal)
    token = marshal_verifier.generate("ok")

    Appsignal.stub(:increment_counter, ->(*) { raise "appsignal down" }) do
      assert_equal "ok", json_verifier.verified(token)
    end
  end

  test "does not mask Marshal.load errors when payload is corrupted" do
    secret = "test-secret-key"
    raw_verifier = ActiveSupport::MessageVerifier.new(
      secret,
      serializer: ActiveSupport::MessageEncryptor::NullSerializer
    )
    corrupted = raw_verifier.generate("\x04\x08truncated")
    json_verifier = ActiveSupport::MessageVerifier.new(secret, serializer: :json_allow_marshal)

    Appsignal.stub(:increment_counter, ->(*) { raise "appsignal down" }) do
      assert_raises(ArgumentError) { json_verifier.verified(corrupted) }
    end
  end

  test "does not report for JSON-serialized messages" do
    sgid = SignedGlobalID.new(
      "gid://csa-admin/ActiveStorage::Blob/999999",
      expires_in: nil,
      for: ActionText::Attachable::LOCATOR_NAME
    ).to_s

    calls = capture_counters do
      ActionText::Attachable.from_attachable_sgids([ sgid ])
    end

    assert_empty calls
  end

  private

  def capture_counters
    calls = []
    Appsignal.stub(:increment_counter, ->(name, value = 1.0, tags = {}) { calls << [ name, value, tags ] }) do
      yield
    end
    calls
  end

  def legacy_global_id_verifier
    GlobalID::Verifier.new(
      Rails.application.key_generator.generate_key("signed_global_ids"),
      serializer: :marshal,
      force_legacy_metadata_serializer: true
    )
  end

  def legacy_active_storage_verifier
    ActiveSupport::MessageVerifier.new(
      Rails.application.key_generator.generate_key("ActiveStorage"),
      serializer: :marshal,
      force_legacy_metadata_serializer: true
    )
  end
end
