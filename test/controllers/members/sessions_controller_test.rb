# frozen_string_literal: true

require "test_helper"

class Members::SessionsControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "members.acme.test"
  end

  test "signed-in login treats logout as a secondary action" do
    sign_in(members(:jane))

    get members_login_path

    assert_response :success
    assert_select "a.btn[href=?]", members_member_path
    assert_select "a.btn.btn-solid", count: 0
    assert_select "button.btn.btn-light", text: /Logout/
    assert_select "button.btn:not(.btn-light)", count: 0
  end
end
