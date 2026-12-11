# frozen_string_literal: true

require "test_helper"

class Members::DeletionConfirmationsControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "members.acme.test"
  end

  def request_deletion_code(member)
    session = login(member)
    post members_account_deletion_request_path
    session.reload
    session
  end

  test "new requires authentication" do
    get new_members_account_deletion_confirmation_path

    assert_redirected_to members_login_path
  end

  test "new renders confirmation page" do
    member = members(:mary)
    request_deletion_code(member)

    get new_members_account_deletion_confirmation_path

    assert_response :success
    assert_select "h1", I18n.t("members.deletion_confirmations.new.title")
    assert_select ".pane--notice", text: /mary@doe\.com/
    assert_select "input[name='code']"
    assert_select "button[type='submit']", text: /#{Regexp.escape(I18n.t('members.deletion_confirmations.new.confirm'))}/
  end

  test "new shows what happens explanation" do
    member = members(:mary)
    request_deletion_code(member)

    get new_members_account_deletion_confirmation_path

    assert_response :success
    assert_select "li", I18n.t("members.deletion_confirmations.new.what_happens.immediate_logout")
    assert_select "li", I18n.t("members.deletion_confirmations.new.what_happens.anonymization_delay")
    assert_select "li", I18n.t("members.deletion_confirmations.new.what_happens.invoices_retained")
  end

  test "create requires authentication" do
    post members_account_deletion_confirmation_path, params: { code: "123456" }

    assert_redirected_to members_login_path
  end

  test "create redirects ineligible member back with alert" do
    member = members(:john) # active member
    session = request_deletion_code(member)
    code = DeletionCode.generate(session)

    post members_account_deletion_confirmation_path, params: { code: code }

    assert_redirected_to new_members_account_deletion_request_path
    assert_equal I18n.t("members.deletion_requests.new.not_eligible"), flash[:alert]
    assert_not member.reload.discarded?
  end

  test "create with valid code discards member and redirects to goodbye" do
    member = members(:mary)
    session = request_deletion_code(member)
    code = DeletionCode.generate(session)

    post members_account_deletion_confirmation_path, params: { code: code }

    assert_redirected_to members_public_page_path("goodbye")
    assert member.reload.discarded?
    assert session.reload.revoked?
  end

  test "create with invalid code re-renders the confirmation" do
    member = members(:mary)
    request_deletion_code(member)

    post members_account_deletion_confirmation_path, params: { code: "000000" }

    assert_response :unprocessable_entity
    assert_select "input#code[value='000000'][aria-invalid='true'][aria-describedby='deletion-code-error']"
    assert_select "span#deletion-code-error[role='alert']", I18n.t("members.deletion_confirmations.create.flash.invalid_code")
    assert_not member.reload.discarded?
  end

  test "create with expired code re-renders the confirmation" do
    member = members(:mary)
    session = request_deletion_code(member)
    code = DeletionCode.generate(session)

    travel 16.minutes do
      post members_account_deletion_confirmation_path, params: { code: code }
    end

    assert_response :unprocessable_entity
    assert_select "span#deletion-code-error[role='alert']", I18n.t("members.deletion_confirmations.create.flash.invalid_code")
    assert_not member.reload.discarded?
  end

  test "create deletes session cookie on success" do
    member = members(:mary)
    session = request_deletion_code(member)
    code = DeletionCode.generate(session)

    post members_account_deletion_confirmation_path, params: { code: code }

    assert_redirected_to members_public_page_path("goodbye")

    # Trying to access a protected page should redirect to login
    get members_account_path
    assert_redirected_to members_login_path
  end

  test "create with blank code re-renders the confirmation" do
    member = members(:mary)
    request_deletion_code(member)

    post members_account_deletion_confirmation_path, params: { code: "" }

    assert_response :unprocessable_entity
    assert_select "span#deletion-code-error[role='alert']", I18n.t("members.deletion_confirmations.create.flash.invalid_code")
  end

  test "create with whitespace-padded valid code works" do
    member = members(:mary)
    session = request_deletion_code(member)
    code = DeletionCode.generate(session)

    post members_account_deletion_confirmation_path, params: { code: "  #{code}  " }

    assert_redirected_to members_public_page_path("goodbye")
    assert member.reload.discarded?
  end

  test "original code is invalidated after failed attempt" do
    member = members(:mary)
    session = request_deletion_code(member)
    original_code = DeletionCode.generate(session)

    # Submit wrong code - this touches updated_at and invalidates the code
    post members_account_deletion_confirmation_path, params: { code: "000000" }
    assert_response :unprocessable_entity

    # Wait to ensure timestamp changes (codes use updated_at.to_i)
    travel 1.second do
      post members_account_deletion_request_path
      assert_redirected_to new_members_account_deletion_confirmation_path

      post members_account_deletion_confirmation_path, params: { code: original_code }
      assert_response :unprocessable_entity
      assert_select "span#deletion-code-error[role='alert']", I18n.t("members.deletion_confirmations.create.flash.invalid_code")
      assert_not member.reload.discarded?
    end
  end
end
