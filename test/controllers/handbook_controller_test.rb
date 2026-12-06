# frozen_string_literal: true

require "test_helper"

class HandbookControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "admin.acme.test"
  end

  test "renders handbook page and respects admin locale" do
    admin = admins(:super)
    login admin

    get handbook_page_path(:getting_started)

    assert_response :success
    assert_select "h2", text: "Getting Started"

    admin.update!(language: "fr")

    get handbook_page_path(:price_reductions)

    assert_response :success
    assert_select "h2", text: I18n.t("features.price_reductions", locale: :fr)
  end
end
