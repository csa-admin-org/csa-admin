# frozen_string_literal: true

require "test_helper"

class Members::NewsletterSubscriptionsControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "members.acme.test"
    postmark_client.reset!
  end

  test "unsubscribe with get request (List-Unsubscribe-Post)" do
    email = "john@doe.com"
    token = Newsletter::Audience.encrypt_email(email)

    assert_difference "EmailSuppression.active.count", 1 do
      get "/newsletters/unsubscribe/#{token}"
    end

    assert_response :success
    suppression = EmailSuppression.active.last
    assert_equal email, suppression.email
    assert_equal "ManualSuppression", suppression.reason
    assert_equal "Customer", suppression.origin
    assert_select "h1", text: /Your email \(j\.\.\.n@do\.\.\.om\) has been removed from the mailing list\./
    assert_select "p", text: "This email address will no longer receive any newsletter from the organization."
    assert_select "p", text: /every part of it/, count: 0
    assert_select "a[href='#{members_newsletter_deliveries_path}']", text: "newsletter section of your member account"
    assert_select "p", text: /You can subscribe again at any time, with the button on this page or later from the newsletter section of your member account\./
    assert_select "form[action='#{members_subscribe_newsletter_path(token)}']"
    assert_equal [
      [ :create_suppressions, "broadcast", email ]
    ], postmark_client.calls
  end

  test "unsubscribe with valid token (short email)" do
    email = "joe@do.com"
    members(:john).update!(emails: email)
    token = Newsletter::Audience.encrypt_email(email)

    assert_difference "EmailSuppression.active.count", 1 do
      get "/newsletters/unsubscribe/#{token}"
    end

    assert_response :success
    assert_select "h1", text: /\(j\.\.\.e@do\.\.\.om\)/
  end

  test "unsubscribe with invalid token" do
    assert_no_difference "EmailSuppression.active.count" do
      get "/newsletters/unsubscribe/invalid"
    end

    assert_response :not_found
    assert_select "h1", text: /This link has expired or is invalid\./
  end

  test "unsubscribe with email no longer linked to a member" do
    token = Newsletter::Audience.encrypt_email("unknown@unknown.com")

    assert_no_difference "EmailSuppression.active.count" do
      get "/newsletters/unsubscribe/#{token}"
    end

    assert_response :not_found
    assert_select "h1", text: /This link has expired or is invalid\./
  end

  test "unsubscribe with POST request (List-Unsubscribe-Post)" do
    token = Newsletter::Audience.encrypt_email("john@doe.com")
    assert_difference "EmailSuppression.active.count", 1 do
      post "/newsletters/unsubscribe/#{token}/post"
    end

    assert_response :success
  end

  test "subscribe back" do
    email = "john@doe.com"
    token = Newsletter::Audience.encrypt_email(email)
    get "/newsletters/unsubscribe/#{token}"
    suppression = EmailSuppression.active.last

    assert_difference "EmailSuppression.active.count", -1 do
      post "/newsletters/subscribe/#{token}"
    end

    assert_response :success
    assert_predicate suppression.reload.unsuppressed_at, :present?
    assert_select "h1", text: /Your email \(j\.\.\.n@do\.\.\.om\) has been added back to the mailing list\./
    assert_select "a[href='#{members_newsletter_deliveries_path}']", text: "newsletter section of your member account"
    assert_select "p", text: /You can change this later from the newsletter section of your member account\./
    assert_equal [
      [ :create_suppressions, "broadcast", email ],
      [ :delete_suppressions, "broadcast", email ]
    ], postmark_client.calls
  end
end
