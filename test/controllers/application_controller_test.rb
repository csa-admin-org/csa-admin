# frozen_string_literal: true

require "test_helper"

class ApplicationControllerTest < ActionDispatch::IntegrationTest
  # InvalidType is raised during format negotiation inside process_action,
  # before rescue_from handlers run — so we need to test it explicitly.

  test "invalid Accept header on admin side returns 415" do
    host! "admin.acme.test"

    get login_path, headers: { "Accept" => "y6U6D" }

    assert_response :unsupported_media_type
  end

  test "invalid Accept header on members side returns 415" do
    host! "members.acme.test"

    get members_login_path, headers: { "Accept" => "k0dZi" }

    assert_response :unsupported_media_type
  end

  test "SQL injection in Accept header on members side returns 415" do
    host! "members.acme.test"

    get members_login_path, headers: { "Accept" => "XOR(if(now()=sysdate(),sleep(15),0))XOR" }

    assert_response :unsupported_media_type
  end

  test "conflicting Client-IP and X-Forwarded-For headers return 400" do
    host! "admin.acme.test"

    get login_path, headers: {
      "Client-IP" => "1.2.3.4",
      "X-Forwarded-For" => "5.6.7.8"
    }

    assert_response :bad_request
  end

  test "conflicting Forwarded and X-Forwarded-For headers return 400" do
    host! "admin.acme.test"

    get login_path, headers: {
      "Forwarded" => "for=1.2.3.4",
      "X-Forwarded-For" => "5.6.7.8"
    }

    assert_response :bad_request
  end

  test "admin layout loads the admin stylesheet" do
    host! "admin.acme.test"

    get login_path

    assert_response :success
    assert_select "link[rel='stylesheet'][href*='admin']"
    assert_select "link[rel='stylesheet'][href*='tailwind']", count: 0
  end

  test "members layout loads the member stylesheet" do
    host! "members.acme.test"

    get members_login_path

    assert_response :success
    assert_select "link[rel='stylesheet'][href*='member']"
    assert_select "link[rel='stylesheet'][href*='tailwind']", count: 0
  end
end
