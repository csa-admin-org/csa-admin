# frozen_string_literal: true

require "test_helper"
require "minitest/mock"

class Demo::SeederCleanupTest < ActiveSupport::TestCase
  test "removes never-used admins older than the invite window and keeps recent ones" do
    Tenant.stub(:demo?, true) do
      Tenant.stub(:demo_language, "en") do
        Tenant.stub(:admin_host, "admin.csa-admin.org") do
          with_env("ULTRA_ADMIN_EMAIL" => admins(:ultra).email) do
            stale = create_demo_admin("stale@example.com", created_at: 3.weeks.ago)
            recent = create_demo_admin("recent@example.com", created_at: 1.week.ago)
            active = create_demo_admin("active@example.com", created_at: 3.weeks.ago)
            create_session(active, last_used_at: 1.day.ago)
            inactive = create_demo_admin("inactive@example.com", created_at: 1.year.ago)
            create_session(inactive, last_used_at: 7.months.ago)
            unopened = create_demo_admin("unopened@example.com", created_at: 3.weeks.ago)
            create_session(unopened, last_used_at: nil)

            Demo::Seeder.new.send(:cleanup_inactive_admins!)

            assert_not Admin.exists?(stale.id)
            assert_not Admin.exists?(inactive.id)
            assert_not Admin.exists?(unopened.id)
            assert Admin.exists?(recent.id)
            assert Admin.exists?(active.id)
            assert Admin.exists?(admins(:ultra).id)
          end
        end
      end
    end
  end

  test "reference cleanup deletes shop product rich texts before ids restart" do
    text = ActionText::RichText.new(
      record_type: "Shop::Product",
      record_id: shop_products(:bread).id,
      name: "description_fr",
      body: "<p>ancien</p>")
    text.save!(validate: false)

    Tenant.stub(:demo?, true) do
      Tenant.stub(:demo_language, "en") do
        Tenant.stub(:admin_host, "admin.csa-admin.org") do
          Demo::Seeder.new.send(:delete_reference_rich_texts!)
        end
      end
    end

    assert_not ActionText::RichText.exists?(text.id)
    assert Shop::Product.exists?(shop_products(:bread).id)
  end

  test "transactional cleanup deletes billing snapshots and purges their files" do
    Current.org.logo.attach(
      io: file_fixture("logo-valid.png").open,
      filename: "logo.png",
      content_type: "image/png")
    snapshot = Billing::Snapshot.create!(
      file: {
        io: StringIO.new("xlsx"),
        filename: "billing.xlsx",
        content_type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
      })
    attachment_id = snapshot.file_attachment.id
    ActiveStorage::Attachment
      .where.not(id: [ attachment_id, Current.org.logo_attachment.id ])
      .delete_all

    connection = ActiveRecord::Base.connection
    connection.execute("PRAGMA defer_foreign_keys = ON")
    Tenant.stub(:demo?, true) do
      Tenant.stub(:demo_language, "en") do
        Tenant.stub(:admin_host, "admin.csa-admin.org") do
          Demo::Seeder.new.send(:clear_transactional_data!)
        end
      end
    end

    assert_not Billing::Snapshot.exists?(snapshot.id)
    assert_not ActiveStorage::Attachment.exists?(attachment_id)
  ensure
    connection&.execute("PRAGMA defer_foreign_keys = OFF")
  end

  private

  def create_demo_admin(email, created_at:)
    admin = Admin.create!(
      name: "Demo Admin",
      email: email,
      language: "en",
      permission: permissions(:super_admin))
    admin.update_columns(created_at: created_at, updated_at: created_at)
    admin
  end

  def create_session(admin, last_used_at:)
    session = Session.create!(
      admin: admin,
      email: admin.email,
      user_agent: "Mozilla/5.0",
      remote_addr: "127.0.0.1")
    session.update_columns(last_used_at: last_used_at) if last_used_at
    session
  end
end
