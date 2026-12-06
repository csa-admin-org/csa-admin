# frozen_string_literal: true

require "test_helper"

class AdminsControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "admin.acme.test"
  end

  def login(admin)
    session = Session.create!(
      admin_email: admin.email,
      remote_addr: "127.0.0.1",
      user_agent: "Test Browser")
    get "/sessions/#{session.generate_token_for(:redeem)}"
  end

  test "admin layout tells the editor that PDFs belong in Attachments" do
    login admins(:super)

    get admins_path

    assert_response :success
    assert_select "body[data-lexxy-invalid-file-alert=?]",
      "Only images in the editor. PDFs go in Attachments below."
    assert_select "body[data-lexxy-uploads-busy-message]", count: 0
  end

  test "index shows a suppressed admin email once with reactivate" do
    admin = admins(:external)
    suppression = suppress_email(admin.email)
    login admins(:super)

    get admins_path

    assert_response :success
    assert_select "tr#admin_#{admin.id} td[data-column=email]" do
      assert_select "s", text: admin.email, count: 1
      assert_select "a[href=?]", "mailto:#{admin.email}", count: 0
      assert_select ".status-tag", text: /hard bounce/i
      assert_select "form[action=?]", email_suppression_path(suppression)
    end
  end

  test "edit shows a warning and reactivate under a suppressed email" do
    admin = admins(:external)
    suppression = suppress_email(admin.email)
    login admins(:super)

    get edit_admin_path(admin)

    assert_response :success
    assert_select ".admin-warning-pane", text: /blocked and cannot receive mail/i
    assert_select ".admin-warning-pane .status-tag", text: /hard bounce/i
    assert_select ".admin-warning-pane a[href=?][data-turbo-method=delete]", email_suppression_path(suppression)
  end

  test "edit shows resend invitation when the admin never signed in" do
    login admins(:super)

    get edit_admin_path(admins(:external))

    assert_response :success
    assert_select "form[action='#{invite_admin_path(admins(:external))}']"
  end

  test "edit hides resend invitation after the admin signed in" do
    admin = admins(:external)
    Session.create!(
      admin: admin,
      email: admin.email,
      remote_addr: "127.0.0.1",
      user_agent: "Test Browser")
    login admins(:super)

    get edit_admin_path(admin)

    assert_response :success
    assert_select "form[action='#{invite_admin_path(admin)}']", false
  end

  test "invite resends the invitation email" do
    login admins(:super)

    assert_enqueued_emails 1 do
      post invite_admin_path(admins(:external))
    end

    assert_redirected_to admins_path
  end

  test "read-only admin does not see reactivate button for suppressed admin email" do
    admin = admins(:external)
    login admin
    suppression = suppress_email(admin.email)

    get admins_path

    assert_response :success
    assert_select "form[action=?]", email_suppression_path(suppression), count: 0

    get edit_admin_path(admin)

    assert_response :success
    assert_select "a[href=?][data-turbo-method=delete]", email_suppression_path(suppression), count: 0
  end

  test "non-ultra superadmin cannot access, update, destroy, or invite ultra admin" do
    ultra = admins(:ultra)
    original_name = ultra.name
    login admins(:super)

    get edit_admin_path(ultra)
    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]

    patch admin_path(ultra), params: { admin: { name: "Tampered" } }
    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]
    assert_equal original_name, ultra.reload.name

    assert_no_difference -> { Admin.count } do
      delete admin_path(ultra)
    end
    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]

    assert_no_enqueued_emails do
      post invite_admin_path(ultra)
    end
    assert_redirected_to root_path
    assert_equal I18n.t("active_admin.access_denied.message"), flash[:alert]
  end
end
