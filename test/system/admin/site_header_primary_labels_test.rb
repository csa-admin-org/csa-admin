# frozen_string_literal: true

require "application_system_test_case"

class SiteHeaderPrimaryLabelsTest < ApplicationSystemTestCase
  test "primary nav links render icon titles and primary label spans" do
    login admins(:super)
    visit "/"

    {
      "members" => Member.model_name.human(count: 2),
      "memberships" => Membership.model_name.human(count: 2),
      "basket_contents" => Basket.model_name.human(count: 2)
    }.each do |item_id, label|
      within "li[data-item-id='#{item_id}'] > a.admin-nav-link" do
        assert_selector "svg.admin-nav-icon.is-text title", text: label, visible: :all
        assert_selector "span.admin-nav-label.is-primary", text: label
      end
    end
  end
end
