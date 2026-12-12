# frozen_string_literal: true

require "test_helper"

class AdminFlashMessagesTest < ActionView::TestCase
  helper IconsHelper

  test "errors and alerts interrupt, notices are polite" do
    view.define_singleton_method(:flash_messages) {
      { "error" => "Nope", "alert" => "Careful", "notice" => "Saved" }
    }

    render partial: "active_admin/flash_messages"

    assert_select ".admin-flash--error[role=alert]", text: "Nope"
    assert_select ".admin-flash--alert[role=alert]", text: "Careful"
    assert_select ".admin-flash--notice[role=status]", text: "Saved"
  end
end
