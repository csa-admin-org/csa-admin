# frozen_string_literal: true

require "application_system_test_case"

class Members::SessionsTest < ApplicationSystemTestCase
  test "creates a new session from email" do
    travel_to "2024-01-01"
    member = members(:john)

    visit "/"
    assert_equal "/login", current_path
    assert_text "Please log in to access your account."

    fill_in "session_email", with: " john@doe.com "
    fill_in_cap
    click_button "Send"
    perform_enqueued_jobs

    session = member.sessions.last

    assert_equal "john@doe.com", session.email
    assert_equal 1, SessionMailer.deliveries.size

    assert_equal "http://members.acme.test/login", current_url
    assert_equal "/login", current_path
    assert_text "If this email is registered, a login link will be sent to you."

    open_email("john@doe.com")
    current_email.click_link "Access my account"

    assert_equal "/deliveries", current_path
    assert_text "You are now logged in."

    delete_session(member)
    visit "/"

    assert_equal "/login", current_path
    assert_text "Please log in to access your account."
  end

  test "does not accept blank email" do
    visit "/"
    assert_equal "/login", current_path

    fill_in "session_email", with: ""
    fill_in_cap
    click_button "Send"
    perform_enqueued_jobs

    assert_equal 0, SessionMailer.deliveries.size

    assert_equal "/sessions", current_path
    assert_selector "span.error", text: "can't be blank"
  end

  test "does not accept invalid email" do
    visit "/"
    assert_equal "/login", current_path

    fill_in "session_email", with: "foo@bar"
    fill_in_cap
    click_button "Send"
    perform_enqueued_jobs

    assert_equal 0, SessionMailer.deliveries.size

    assert_equal "/sessions", current_path
    assert_selector "span.error", text: "is invalid"
  end

  test "does not disclose unknown email" do
    visit "/"
    assert_equal "/login", current_path

    fill_in "session_email", with: "unknown@member.com"
    fill_in_cap
    click_button "Send"
    perform_enqueued_jobs

    assert_equal 0, SessionMailer.deliveries.size

    assert_equal "http://members.acme.test/login", current_url
    assert_equal "/login", current_path
    assert_text "If this email is registered, a login link will be sent to you."
    assert_no_selector "span.error"
  end

  test "shows an error for suppressed email" do
    suppress_email(members(:john).emails_array.first)

    visit "/"
    fill_in "session_email", with: members(:john).emails_array.first
    fill_in_cap
    click_button "Send"
    perform_enqueued_jobs

    assert_equal 0, SessionMailer.deliveries.size

    assert_equal "/login", current_path
    assert_text "This email address is blocked. Please contact the organization."
    assert_no_text "If this email is registered, a login link will be sent to you."
    assert_no_selector "span.error"
  end

  test "does not disclose discarded member email" do
    member = discardable_member
    email = member.emails_array.first
    member.discard

    visit "/"
    fill_in "session_email", with: email
    fill_in_cap
    click_button "Send"
    perform_enqueued_jobs

    assert_equal 0, SessionMailer.deliveries.size

    assert_equal "/login", current_path
    assert_text "If this email is registered, a login link will be sent to you."
    assert_no_selector "span.error"
  end

  test "cannot redeem old session token" do
    session = create_session(members(:john))
    token = session.generate_token_for(:redeem)

    travel 15.minutes + 1.second
    visit "/sessions/#{token}"

    assert_equal "/login", current_path

    assert_text "Your login link is no longer valid. Please request a new one."
  end

  test "cannot redeem admin session token on member login" do
    session = create_session(admins(:ultra))
    token = session.generate_token_for(:redeem)

    visit "/sessions/#{token}"

    assert_equal "/login", current_path
    assert_text "Your login link is no longer valid. Please request a new one."
    assert_nil session.reload.redeemed_at
  end

  test "cannot redeem session token more than once" do
    session = create_session(members(:john))
    token = session.generate_token_for(:redeem)

    assert_changes -> { session.reload.redeemed_at }, from: nil do
      visit "/sessions/#{token}"
    end
    assert_text "You are now logged in."

    Capybara.reset_sessions!
    visit "/sessions/#{token}"

    assert_equal "/login", current_path
    assert_text "Your login link is no longer valid. Please request a new one."
  end

  test "logout session without email" do
    member = members(:john)
    sign_in(member)
    member.sessions.last.update!(email: nil)

    visit "/"

    assert_equal "/login", current_path
    assert_text "Please log in to access your account."
  end

  test "logout expired session" do
    member = members(:john)
    sign_in(member)
    member.sessions.last.update!(created_at: 1.year.ago)

    visit "/"

    assert_equal "/login", current_path
    assert_text "Your session has expired, please log in again."

    visit "/"

    assert_equal "/login", current_path
    assert_text "Please log in to access your account."
  end

  test "update last usage column every hour when using the session" do
    member = members(:john)

    travel_to Time.new(2018, 7, 6, 1) do
      login(member)

      session = member.sessions.last
      assert_equal Time.new(2018, 7, 6, 1), session.last_used_at
      assert_equal "127.0.0.1", session.last_remote_addr
      assert_equal "Other", session.last_user_agent.to_s
    end

    travel_to Time.new(2018, 7, 6, 1, 59) do
      visit "/"
      assert_equal Time.new(2018, 7, 6, 1), member.sessions.last.last_used_at
    end

    travel_to Time.new(2018, 7, 6, 2, 0, 1) do
      visit "/"
      assert_equal Time.new(2018, 7, 6, 2, 0, 1), member.sessions.last.last_used_at
    end
  end

  test "login page asks to log out when already signed in" do
    sign_in(members(:john))

    visit "/login"

    assert_equal "/login", current_path
    assert_text "You are already logged in to an account. Log out first."
    assert_button "Logout"
    assert_no_field "session_email"
  end

  test "refuses another member login token until logout" do
    sign_in(members(:john))
    other = create_session(members(:jane))
    token = other.generate_token_for(:redeem)

    visit "/sessions/#{token}"

    assert_equal "/login", current_path
    assert_text "You are already logged in to an account. Log out first."
    assert_nil other.reload.redeemed_at

    click_button "Logout"
    visit "/sessions/#{token}"

    assert_text "You are now logged in."
    assert other.reload.redeemed_at?
  end

  test "revoke session on logout" do
    member = members(:john)
    sign_in(member)
    session = member.sessions.last

    visit "/"

    assert_changes -> { session.reload.revoked_at }, from: nil do
      click_button "Logout"
    end

    visit "/"

    assert_equal "/login", current_path
    assert_text "Please log in to access your account."
  end
end
