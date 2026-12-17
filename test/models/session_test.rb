# frozen_string_literal: true

require "test_helper"
require "minitest/mock"

class SessionTest < ActiveSupport::TestCase
  test "validates email format with regex only" do
    session = Session.new(
      remote_addr: "127.0.0.1",
      user_agent: "Test Browser")
    session.admin_email = admins(:ultra).email
    called_with = nil

    Truemail.stub(:valid?, ->(email, with: nil) {
      called_with = { email: email, with: with }
      true
    }) do
      assert session.valid?
    end

    assert_equal admins(:ultra).email, called_with[:email]
    assert_equal :regex, called_with[:with]
  end

  test "rejects invalid email format" do
    session = Session.new(
      remote_addr: "127.0.0.1",
      user_agent: "Test Browser")
    session.admin_email = "@foo"

    assert_not session.valid?
    assert_includes session.errors[:email], "is invalid"
  end

  test "email must not be suppressed" do
    session = sessions(:john)
    assert session.valid?

    EmailSuppression.suppress!(session.email,
      stream_id: "broadcast",
      origin: "Recipient",
      reason: "HardBounce")
    assert session.valid?

    EmailSuppression.suppress!(session.email,
      stream_id: "outbound",
      origin: "Recipient",
      reason: "HardBounce")
    assert_not session.valid?
  end

  test "admin-originated session allows outbound suppressed email" do
    admin = admins(:ultra)
    session = Session.new(
      admin: admin,
      member: members(:john),
      email: admin.email,
      remote_addr: "127.0.0.1",
      user_agent: "Test Browser")
    assert session.admin_originated?

    EmailSuppression.suppress!(admin.email,
      stream_id: "outbound",
      origin: "Recipient",
      reason: "HardBounce")
    assert session.valid?
    assert_not sessions(:ultra).valid?
  end

  test "generates a unique random token on create" do
    first = create_session(admins(:ultra))
    second = create_session(admins(:ultra))

    assert_equal 36, first.token.length
    assert_equal 36, second.token.length
    assert_not_equal first.token, second.token
  end

  test "ransackable attributes exclude token and sensitive columns" do
    attributes = Session.ransackable_attributes
    assert_not_includes attributes, "token"
    assert_not_includes attributes, "email"
    assert_not_includes attributes, "remote_addr"
    assert_not_includes attributes, "last_remote_addr"
  end

  test "redeem! generates a token when missing on a pre-existing row" do
    session = create_session(admins(:ultra))
    session.update_column(:token, nil)

    session.redeem!

    assert_equal 36, session.reload.token.length
    assert_predicate session, :redeemed_at?

    original_token = session.token
    session.redeem!
    assert_equal original_token, session.reload.token
  end

  test "request= falls back to dash when HTTP_USER_AGENT is empty" do
    request = ActionDispatch::TestRequest.create("HTTP_USER_AGENT" => "", "REMOTE_ADDR" => "127.0.0.1")
    session = Session.new(admin_email: admins(:ultra).email, request: request)

    assert_equal "-", session.user_agent
    assert_equal "127.0.0.1", session.remote_addr
    assert session.valid?
  end

  test "usable scope with email, redeemed, and not revoked" do
    session = sessions(:john)
    session.update!(revoked_at: nil, redeemed_at: Time.current)
    assert_includes members(:john).sessions.usable, session
  end

  test "usable scope without email" do
    session = sessions(:john)
    session.update!(email: nil)
    assert_empty members(:john).sessions.usable
  end

  test "usable scope revoked" do
    session = sessions(:john)
    session.update!(revoked_at: Time.current)
    assert_empty members(:john).sessions.usable
  end

  test "usable scope unredeemed" do
    session = sessions(:john)
    session.update!(redeemed_at: nil)
    assert_empty members(:john).sessions.usable
  end

  test "redeem token is tenant-specific" do
    session = create_session(admins(:ultra))
    token = session.generate_token_for(:redeem)

    with_tenant("other") do
      assert_nil Session.find_by_token_for(:redeem, token)
      assert_nil Session.redeem_token(token, owner_type: :admin)
    end
  end

  test "redeem token generation requires a tenant context" do
    session = create_session(admins(:ultra))

    error = assert_raises(RuntimeError) do
      with_tenant(nil) { session.generate_token_for(:redeem) }
    end
    assert_equal "Cannot generate session redeem token outside tenant context", error.message
  end

  test "demo invite token lasts one week and stays tenant-bound" do
    session = create_session(admins(:ultra))
    token = session.generate_token_for(:demo_invite)

    travel 15.minutes + 1.second do
      assert_equal session, Session.redeem_token(token, owner_type: :admin)
      assert_nil Session.find_by_token_for(:redeem, token)
    end

    with_tenant("other") do
      assert_nil Session.find_by_token_for(:demo_invite, token)
      assert_nil Session.redeem_token(token, owner_type: :admin)
    end

    travel 1.week + 1.second do
      assert_nil Session.find_by_token_for(:demo_invite, token)
      assert_nil Session.redeem_token(token, owner_type: :admin)
    end
  end

  test "redeem token still expires after 15 minutes" do
    session = create_session(admins(:ultra))
    token = session.generate_token_for(:redeem)

    travel 15.minutes + 1.second do
      assert_nil Session.find_by_token_for(:redeem, token)
      assert_nil Session.redeem_token(token, owner_type: :admin)
    end
  end

  test "demo invite token generation requires a tenant context" do
    session = create_session(admins(:ultra))

    error = assert_raises(RuntimeError) do
      with_tenant(nil) { session.generate_token_for(:demo_invite) }
    end
    assert_equal "Cannot generate session redeem token outside tenant context", error.message
  end

  test "redeem token can be reused until the session is used" do
    session = create_session(admins(:ultra))
    token = session.generate_token_for(:redeem)

    assert_equal session, Session.redeem_token(token, owner_type: :admin)
    redeemed_at = session.reload.redeemed_at
    assert_predicate session, :redeemed_at?

    travel 1.second do
      assert_equal session, Session.redeem_token(token, owner_type: :admin)
      assert_equal redeemed_at, session.reload.redeemed_at
    end

    session.update!(last_used_at: Time.current)

    assert_nil Session.redeem_token(token, owner_type: :admin)
  end

  test "redeeming a stale session copy cannot bypass used session rejection" do
    session = create_session(admins(:ultra))
    stale_copy = Session.find(session.id)

    session.update!(last_used_at: Time.current)

    assert_nil stale_copy.redeem_as(:admin)
  end

  test "redeem token is invalidated when the session is revoked" do
    session = create_session(admins(:ultra))
    token = session.generate_token_for(:redeem)

    session.revoke!

    assert_nil Session.redeem_token(token, owner_type: :admin)
  end

  test "redeem token must match the expected owner type" do
    session = create_session(members(:john))
    token = session.generate_token_for(:redeem)

    assert_nil Session.redeem_token(token, owner_type: :admin)
    assert_nil session.reload.redeemed_at
  end

  test "redeem token is rejected for expired session" do
    session = create_session(admins(:ultra))
    session.update!(created_at: Session::EXPIRATION.ago - 1.second)
    token = session.generate_token_for(:redeem)

    assert_nil Session.redeem_token(token, owner_type: :admin)
    assert_nil session.reload.redeemed_at
  end

  test "redeem token is rejected for unusable session" do
    session = create_session(admins(:ultra))
    session.update!(email: nil)
    token = session.generate_token_for(:redeem)

    assert_nil Session.redeem_token(token, owner_type: :admin)
    assert_nil session.reload.redeemed_at
  end

  test "expired after a year" do
    travel_to "2025-01-01"
    session = Session.new(email: "john@doe.com", created_at: Time.current)
    assert_not session.expired?

    travel 1.year + 1.second
    assert session.expired?
  end

  test "expires after an hour for member session originated from admin" do
    travel_to "2025-01-01"
    session = Session.new(
      admin: admins(:ultra),
      member: members(:john),
      created_at: Time.current)

    assert session.admin_originated?
    assert_not session.expired?

    travel 6.hours + 1.second
    assert session.expired?
  end

  test "revoke!" do
    session = sessions(:john)

    assert_changes -> { session.revoked_at }, from: nil do
      session.revoke!
    end

    assert session.revoked?
  end

  test "clear stale sessions" do
    travel_to "2026-01-01" do
      stale_session = create_session(admins(:ultra))
      stale_session.update!(created_at: Session::RETENTION.ago - 1.second)
      retained_session = create_session(members(:john))
      retained_session.update!(created_at: Session::RETENTION.ago)
      page_visit = Demo::PageVisit.create!(
        admin: admins(:ultra),
        session: stale_session,
        path: "/",
        controller_name: "dashboard",
        action_name: "index",
        page_key: "dashboard#index",
        status: 200)
      audit = Audit.create!(
        auditable: members(:john),
        session: stale_session,
        audited_changes: { "name" => [ "John", "Johnny" ] })

      Session.clear_stale!

      assert_not Session.exists?(stale_session.id)
      assert_not Demo::PageVisit.exists?(page_visit.id)
      assert_nil audit.reload.session_id
      assert Session.exists?(retained_session.id)
    end
  end

  test "cannot find discarded member by email" do
    member = discardable_member
    email = member.emails_array.first
    member.discard

    session = Session.new(remote_addr: "127.0.0.1", user_agent: "Test Browser")
    session.member_email = email

    assert_nil session.member
    assert_not session.valid?
  end

  test "deliver_login_email! tracks MailDelivery for the session email" do
    session = create_session(members(:john))

    assert_enqueued_with(job: MailDelivery::ProcessJob, queue: "critical") do
      assert_difference -> { MailDelivery.count }, 1 do
        session.deliver_login_email!
      end
    end

    delivery = MailDelivery.last
    assert delivery.session?
    assert_equal session, delivery.mailables.first
    assert_equal "created", delivery.action
    assert_equal [ session.email ], delivery.emails.map(&:email)
  end

  test "deliver_deletion_confirmation_email! tracks MailDelivery for the session email" do
    session = create_session(members(:mary))

    assert_difference -> { MailDelivery.count }, 1 do
      session.deliver_deletion_confirmation_email!
    end

    delivery = MailDelivery.last
    assert delivery.session?
    assert_equal "deletion_confirmation", delivery.action
    assert_equal [ session.email ], delivery.emails.map(&:email)
  end

  test "processing a login email stores the preview and sends to the session email" do
    session = create_session(members(:john))
    session.deliver_login_email!

    perform_enqueued_jobs

    delivery = MailDelivery.last
    sent = ActionMailer::Base.deliveries.last
    sent_html = sent.html_part&.body&.decoded || sent.body.to_s
    assert_equal "processing", delivery.reload.state
    assert_equal I18n.t("session_mailer.new_member_session_email.subject"), delivery.subject
    assert_includes delivery.content, "Access my account"
    assert_includes sent_html, "/sessions/"
    assert_not_includes delivery.content, "/sessions/"
    assert_not_includes delivery.mail_preview, "/sessions/"
    assert_equal [ session.email ], sent.to
  end
end
