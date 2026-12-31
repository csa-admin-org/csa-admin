# frozen_string_literal: true

# Track remaining Marshal-serialized messages before dropping
# `config.active_support.message_serializer = :json_allow_marshal` in favor of
# Rails 8.2's `:json` default. Reports only low-cardinality metadata (never
# serialized bytes, deserialized values, record IDs, or PII).
module MessageSerializerFallback
  METRIC_NAME = "message_serializer_fallback"

  SERIALIZER_FRAME = "lib/active_support/messages/serializer_with_fallback.rb"

  INTERNAL_FRAMES = [
    "initializers/message_serializer_fallback.rb",
    "lib/appsignal/",
    "lib/active_support/notifications",
    "lib/active_support/messages/",
    "lib/active_support/message_verifier.rb",
    "lib/active_support/message_encryptor.rb",
    "lib/global_id/verifier.rb"
  ].freeze

  module_function

  def report(event, locations: caller_locations(1, 60))
    payload = event.payload || {}
    tags = {
      serializer: payload[:serializer].to_s,
      fallback: payload[:fallback].to_s,
      purpose: classify_purpose(locations),
      tenant: Tenant.current || "none"
    }
    Appsignal.increment_counter(METRIC_NAME, 1, tags)
  rescue StandardError
    # Telemetry must never break message deserialization or mask Marshal.load errors.
    nil
  end

  def classify_purpose(locations)
    serializer_index = locations.index { |loc| loc.path&.include?(SERIALIZER_FRAME) }
    relevant = serializer_index ? locations[(serializer_index + 1)..] : locations
    boundary_index = relevant.index { |loc| !internal_frame?(loc.path) }
    return "unknown" unless boundary_index

    boundary = relevant[boundary_index]
    path = boundary.path.to_s
    outer_paths = relevant[(boundary_index + 1)..].filter_map(&:path)

    if path.include?("lib/global_id/")
      action_text_attachable?(outer_paths) ? "action_text_attachable" : "signed_global_id"
    elsif path.include?("lib/active_record/signed_id.rb")
      active_storage_blob?(outer_paths) ? "active_storage_blob" : "active_record_signed_id"
    elsif path.include?("initializers/active_storage_signed_id.rb")
      "active_storage_blob"
    elsif path.include?("active_storage/variation.rb")
      "active_storage_variation"
    elsif path.include?("lib/active_record/token_for.rb")
      "active_record_token_for"
    elsif path.include?("lib/action_dispatch/middleware/cookies.rb") && boundary.base_label == "parse"
      "cookies"
    else
      "unknown"
    end
  end

  def internal_frame?(path)
    return true if path.nil?

    INTERNAL_FRAMES.any? { |frame| path.include?(frame) }
  end

  def action_text_attachable?(outer_paths)
    outer_paths.any? { |path| path.include?("lib/action_text/attachable") }
  end

  def active_storage_blob?(outer_paths)
    outer_paths.any? { |path|
      path.include?("active_storage/blob.rb") ||
        path.include?("initializers/active_storage_signed_id.rb")
    }
  end
end

ActiveSupport::Notifications.subscribe("message_serializer_fallback.active_support") do |event|
  MessageSerializerFallback.report(event)
end
