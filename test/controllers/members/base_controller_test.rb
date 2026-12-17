# frozen_string_literal: true

require "test_helper"

class Members::BaseControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "members.acme.test"
    travel_to "2024-06-07"
    Current.reset
  end

  test "auto signs in a demo member in development when auto_sign_in_admin_email is configured" do
    with_demo_tenant do
      with_env("AUTO_SIGN_IN_ADMIN_EMAIL" => "admin@example.com") do
        Rails.env.stub(:development?, true) do
          assert_difference -> { Session.member.count }, 1 do
            get members_deliveries_path
          end
        end
      end
    end

    assert_response :success
    session = Session.member.last
    assert_equal expected_demo_member, session.member
    assert_predicate session, :redeemed_at?

    with_demo_tenant do
      with_env("AUTO_SIGN_IN_ADMIN_EMAIL" => "admin@example.com") do
        Rails.env.stub(:development?, true) do
          assert_no_difference -> { Session.member.count } do
            get members_deliveries_path
          end
        end
      end
    end

    assert_response :success
  end

  test "does not auto sign in on a non-demo tenant" do
    with_env("AUTO_SIGN_IN_ADMIN_EMAIL" => "admin@example.com") do
      Rails.env.stub(:development?, true) do
        assert_no_difference -> { Session.member.count } do
          get members_deliveries_path
        end
      end
    end

    assert_redirected_to members_login_path
  end

  test "does not auto sign in outside development" do
    with_demo_tenant do
      with_env("AUTO_SIGN_IN_ADMIN_EMAIL" => "admin@example.com") do
        assert_no_difference -> { Session.member.count } do
          get members_deliveries_path
        end
      end
    end

    assert_redirected_to members_login_path
  end

  test "does not auto sign in without auto_sign_in_admin_email" do
    with_demo_tenant do
      with_env("AUTO_SIGN_IN_ADMIN_EMAIL" => nil) do
        Rails.env.stub(:development?, true) do
          assert_no_difference -> { Session.member.count } do
            get members_deliveries_path
          end
        end
      end
    end

    assert_redirected_to members_login_path
  end

  test "does not auto sign in on public registration or login pages" do
    with_demo_tenant do
      with_env("AUTO_SIGN_IN_ADMIN_EMAIL" => "admin@example.com") do
        Rails.env.stub(:development?, true) do
          assert_no_difference -> { Session.member.count } do
            get new_members_member_path
            get members_login_path
          end
        end
      end
    end

    assert_response :success
  end

  test "keeps an existing member session instead of auto signing in another member" do
    existing = members(:jane)
    session = Session.create!(
      member: existing,
      email: existing.emails_array.first,
      remote_addr: "127.0.0.1",
      user_agent: "Test Browser")
    get "/sessions/#{session.generate_token_for(:redeem)}"

    with_demo_tenant do
      with_env("AUTO_SIGN_IN_ADMIN_EMAIL" => "admin@example.com") do
        Rails.env.stub(:development?, true) do
          assert_no_difference -> { Session.member.count } do
            get members_deliveries_path
          end
        end
      end
    end

    assert_response :success
    assert_equal existing, Session.member.last.member
  end

  test "renders bundled logo instead of attached demo logo when screenshot=true in development" do
    attach_logo

    with_demo_tenant do
      with_env("ASSET_HOST" => "https://cdn.csa-admin.test", "AUTO_SIGN_IN_ADMIN_EMAIL" => "admin@example.com") do
        Rails.env.stub(:development?, true) do
          get members_deliveries_path, params: { screenshot: "true" }
        end
      end
    end

    assert_response :success
    assert_select "img.member-logo[src*='/assets/logo']"
    assert_select "img.member-logo[src*='/logos/']", count: 0
  end

  test "keeps attached demo logo without screenshot=true" do
    attach_logo

    with_demo_tenant do
      with_env("ASSET_HOST" => "https://cdn.csa-admin.test", "AUTO_SIGN_IN_ADMIN_EMAIL" => "admin@example.com") do
        Rails.env.stub(:development?, true) do
          get members_deliveries_path
        end
      end
    end

    assert_response :success
    assert_select "img.member-logo[src='https://cdn.csa-admin.test/logos/acme']"
  end

  test "ignores screenshot=true logo override outside development and on non-demo tenants" do
    attach_logo
    existing = members(:jane)
    session = Session.create!(
      member: existing,
      email: existing.emails_array.first,
      remote_addr: "127.0.0.1",
      user_agent: "Test Browser")
    get "/sessions/#{session.generate_token_for(:redeem)}"

    with_env("ASSET_HOST" => "https://cdn.csa-admin.test") do
      with_demo_tenant do
        get members_deliveries_path, params: { screenshot: "true" }
      end
      assert_response :success
      assert_select "img.member-logo[src='https://cdn.csa-admin.test/logos/acme']"

      Rails.env.stub(:development?, true) do
        get members_deliveries_path, params: { screenshot: "true" }
      end
      assert_response :success
      assert_select "img.member-logo[src='https://cdn.csa-admin.test/logos/acme']"
    end
  end

  private

  def attach_logo
    blob = ActiveStorage::Blob.create_and_upload!(
      io: file_fixture("logo-valid.png").open,
      filename: "logo.png",
      content_type: "image/png")
    Current.org.logo.attach(blob)
    Current.org.save!
  end

  def expected_demo_member
    Member.kept.joins(:memberships).merge(Membership.current).order(:id).first
  end
end
