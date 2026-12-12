# frozen_string_literal: true

require "test_helper"

class CapHelperTest < ActionView::TestCase
  test "raises in production when site key is missing" do
    Current.org.update!(cap_site_key: nil)

    with_rails_env("production") do
      error = assert_raises(RuntimeError) { cap_token_field }

      assert_equal "Missing Cap site key for acme", error.message
    end
  end

  test "renders development site key in development" do
    with_env("CAP_DEVELOPMENT_SITE_KEY" => "development-site-key") do
      with_rails_env("development") do
        html = cap_token_field

        assert_includes html, "data-cap-api-endpoint-value=\"https://cap.csa-admin.org/development-site-key/\""
        assert_includes html, "data-cap-verifying-message-value=\"Checking…\""
        assert_includes html, "data-cap-try-again-message-value=\"Try again\""
        assert_includes html, "Checking…"
        assert_includes html, "cap-status"
        assert_includes html, "data-cap-failed-message-value=\"Security verification failed. Please reload the page.\""
        assert_includes html, "data-cap-target=\"tooltipTemplate\""
        assert_includes html, "data-tooltip-target=\"content\""
        assert_match %r{<span class="tooltip-body"></span>}, html
      end
    end
  end

  test "widget keeps the public API URL when an internal URL is set" do
    with_env(
      "CAP_DEVELOPMENT_SITE_KEY" => "development-site-key",
      "CAP_INTERNAL_API_URL" => "http://cap.internal") do
      with_rails_env("development") do
        html = cap_token_field

        assert_includes html, "data-cap-api-endpoint-value=\"https://cap.csa-admin.org/development-site-key/\""
        assert_includes html, "data-cap-wasm-url-value=\"https://cap.csa-admin.org/assets/cap_wasm_bg.wasm\""
        assert_not_includes html, "http://cap.internal"
      end
    end
  end
end
