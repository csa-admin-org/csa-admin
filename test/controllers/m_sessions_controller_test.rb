# frozen_string_literal: true

require "test_helper"

class MSessionsControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "admin.acme.test"
    login admins(:ultra)
  end

  test "pagination uses the session name and datetime filters label From and To" do
    get m_sessions_path

    assert_response :success
    assert_select "h1.admin-page-title", text: "Sessions"
    assert_select ".pagination-information", text: /Session/
    assert_select ".pagination-information", text: /M Session/, count: 0
    assert_select ".filters-form-input-group[role='group'][aria-labelledby='q_last_used_at_label']" do
      assert_select "label.filters-form-range-label[for='q_last_used_at_gteq']", text: "From"
      assert_select "label.filters-form-range-label[for='q_last_used_at_lteq']", text: "To"
    end
    assert_select ".filters-form-input-group[role='group'][aria-labelledby='q_created_at_label']" do
      assert_select "label.filters-form-range-label[for='q_created_at_gteq']", text: "From"
      assert_select "label.filters-form-range-label[for='q_created_at_lteq']", text: "To"
    end
  end

  test "filtered empty state uses Sessions rather than M Sessions" do
    get m_sessions_path, params: { q: { last_user_agent_cont: "zzzz-no-such-agent" } }

    assert_response :success
    assert_select ".empty-state-title", text: /No Sessions found/
    assert_select ".empty-state-title", text: /M Session/, count: 0
  end
end
