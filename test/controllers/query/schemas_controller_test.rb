# frozen_string_literal: true

require "test_helper"

class Query::SchemasControllerTest < ActionDispatch::IntegrationTest
  include Query::TestHelper

  test "schema endpoints return 200" do
    query_get "/acme/schema"

    assert_response :success
    assert_includes json_response["rows"].flatten, "members"

    query_get "/acme/schema/organizations"

    assert_response :success
    names = json_response["columns"].map { |col| col["name"] }
    assert_includes names, "name"
  end

  test "missing or internal table is 404" do
    query_get "/acme/schema/sqlite_master"
    assert_response :not_found

    query_get "/acme/schema/nope"
    assert_response :not_found
  end

  test "models endpoint returns 200" do
    query_get "/acme/models"

    assert_response :success
    tables = json_response.map { |row| row["table_name"] }
    assert_includes tables, "members"
  end
end
