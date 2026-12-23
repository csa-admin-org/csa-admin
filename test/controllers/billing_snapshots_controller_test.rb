# frozen_string_literal: true

require "test_helper"

class BillingSnapshotsControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "admin.acme.test"
    login admins(:super)
  end

  test "redirects to attached snapshot file" do
    snapshot = Billing::Snapshot.create!(
      file: {
        io: StringIO.new("xlsx"),
        filename: "billing.xlsx",
        content_type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
      })

    get billing_snapshot_path(snapshot)

    assert_redirected_to %r{\Ahttp://admin\.acme\.test/rails/active_storage/blobs/}
  end

  test "returns not found when snapshot file is missing" do
    snapshot = Billing::Snapshot.create!

    get billing_snapshot_path(snapshot)

    assert_response :not_found
  end
end
