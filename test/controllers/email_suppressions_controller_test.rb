# frozen_string_literal: true

require "test_helper"

class EmailSuppressionsControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "admin.acme.test"
  end

  test "read-only admin cannot unsuppress an email" do
    suppression = suppress_email("member@acme.test")
    login admins(:external)

    delete email_suppression_path(suppression)

    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]
    assert suppression.reload.active?
  end

  test "billing writer without member, newsletter, or depot rights cannot unsuppress an email" do
    admins(:external).permission.update!(rights: { billing: :write })
    suppression = suppress_email("member@acme.test")
    login admins(:external)

    delete email_suppression_path(suppression)

    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]
    assert suppression.reload.active?
  end

  test "member writer can unsuppress an email" do
    admins(:external).permission.update!(rights: { member: :write })
    suppression = suppress_email("member@acme.test")
    login admins(:external)

    delete email_suppression_path(suppression)

    assert_redirected_to root_path
    assert_nil flash[:alert]
    assert_not suppression.reload.active?
  end

  test "newsletter writer can unsuppress an email" do
    admins(:external).permission.update!(rights: { newsletter: :write })
    suppression = suppress_email("member@acme.test")
    login admins(:external)

    delete email_suppression_path(suppression)

    assert_redirected_to root_path
    assert_nil flash[:alert]
    assert_not suppression.reload.active?
  end

  test "depot writer can unsuppress an email" do
    admins(:external).permission.update!(rights: { depot: :write })
    suppression = suppress_email("depot@acme.test")
    login admins(:external)

    delete email_suppression_path(suppression)

    assert_redirected_to root_path
    assert_nil flash[:alert]
    assert_not suppression.reload.active?
  end

  test "non-unsuppressable spam complaint is denied even for superadmin" do
    suppression = suppress_email("spam@acme.test", reason: "SpamComplaint")
    login admins(:super)

    delete email_suppression_path(suppression)

    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]
    assert suppression.reload.active?
  end

  private

  def login(admin)
    session = Session.create!(
      admin_email: admin.email,
      remote_addr: "127.0.0.1",
      user_agent: "Test Browser")
    get "/sessions/#{session.generate_token_for(:redeem)}"
  end
end
