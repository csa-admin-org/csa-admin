# frozen_string_literal: true

require "test_helper"

class LiquidPromptsControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "admin.acme.test"
    login(admins(:ultra))
  end

  test "returns output and tag prompt items for mail_template" do
    get liquid_prompts_path(surface: "mail_template", title: "invoice_created", context: "output", blocks: "true")
    assert_response :success
    assert_includes response.body, "{{ invoice.amount }}"
    assert_includes response.body, "<liquid-button"
    assert_not_includes response.body, "invoice.only_partially_paid"

    get liquid_prompts_path(surface: "mail_template", title: "invoice_created", context: "tag")
    assert_response :success
    assert_includes response.body, "invoice.only_partially_paid"
    assert_not_includes response.body, "{{ invoice.amount }}"
  end

  test "returns public-only prompt items for public newsletter block" do
    get liquid_prompts_path(surface: "newsletter_block", public: "true", context: "output")
    assert_response :success
    assert_includes response.body, "{{ organization.name }}"
    assert_includes response.body, "{{ today }}"
    assert_not_includes response.body, "member.name"
  end

  test "returns block and variable prompt items for newsletter_template without content block" do
    get liquid_prompts_path(surface: "newsletter_template", context: "output", blocks: "true")
    assert_response :success
    assert_includes response.body, "<liquid-button"
    assert_not_includes response.body, "<liquid-content"
    assert_includes response.body, "{{ basket.description }}"
  end

  test "returns 404 for unknown surface or title" do
    get liquid_prompts_path(surface: "mail_template", title: "does_not_exist")
    assert_response :not_found

    get liquid_prompts_path(surface: "does_not_exist")
    assert_response :not_found
  end

  test "redirects unauthenticated requests to login" do
    delete logout_path
    get liquid_prompts_path(surface: "mail_template", title: "invoice_created")
    assert_redirected_to login_url
  end
end
