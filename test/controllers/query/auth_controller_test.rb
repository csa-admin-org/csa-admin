# frozen_string_literal: true

require "test_helper"

class Query::AuthControllerTest < ActionDispatch::IntegrationTest
  include Query::TestHelper

  test "requires token" do
    query_get "/", token: "nope"

    assert_response :unauthorized
    assert_equal "unauthorized", json_response["error"]
  end

  test "organization api_token is unauthorized" do
    query_get "/", token: Current.org.api_token

    assert_response :unauthorized
  end

  test "query token cannot use organization /api/v1" do
    with_env("APP_DOMAIN" => "acme.test") do
      with_query_token do |token|
        authorization = ActionController::HttpAuthentication::Token.encode_credentials(token.secret)
        host! "admin.acme.test"
        get "/api/v1/configuration", headers: {
          "ACCEPT" => "application/json",
          "AUTHORIZATION" => authorization
        }
      end
    end

    assert_response :unauthorized
  end

  test "wildcard token denies demo tenant on schema endpoint with 404" do
    original_exists = Tenant.method(:exists?)
    Tenant.stub(:exists?, ->(slug) { slug == "demo-en" || original_exists.call(slug) }) do
      Tenant.stub(:switch, ->(*) { flunk "must not switch into demo tenant" }) do
        query_get "/demo-en/schema"
      end
    end

    assert_response :not_found
    assert_equal "not_found", json_response["error"]
  end

  test "rate limits authenticated and unauthenticated requests with 429" do
    store = ActiveSupport::Cache::MemoryStore.new
    Query::BaseController.cache_store.stub(:increment, ->(*args, **kwargs) { store.increment(*args, **kwargs) }) do
      60.times do
        query_get "/"
        assert_response :success
      end

      query_get "/"
      assert_response :too_many_requests
      assert_equal "rate_limited", json_response["error"]

      60.times do
        query_get "/", token: "invalid"
        assert_response :unauthorized
      end

      query_get "/", token: "invalid"
      assert_response :too_many_requests
      assert_equal "rate_limited", json_response["error"]
    end
  end
end
