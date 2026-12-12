# frozen_string_literal: true

require "test_helper"

class ShopTagsControllerTest < ActionDispatch::IntegrationTest
  setup do
    host! "admin.acme.test"
    org(features: Current.org.features | [ :shop ])
    login admins(:super)
  end

  test "new renders accessible emoji picker with named clear control" do
    get new_shop_tag_path

    assert_response :success
    assert_select "label#shop_tag_emoji_label[for='shop_tag_emoji_button']"
    assert_select "button#shop_tag_emoji_button[aria-haspopup='listbox'][aria-expanded='false'][aria-controls='shop_tag_emoji_grid'][aria-labelledby='shop_tag_emoji_label shop_tag_emoji_glyph']"
    assert_select "div#shop_tag_emoji_grid[role='listbox'][aria-labelledby='shop_tag_emoji_label']" do
      assert_select "button.shop-tag-emoji-clear[role='option'][tabindex='-1'][aria-selected='true'][aria-label=?]",
        I18n.t("shop.tag.clear_emoji")
      assert_select "button.shop-tag-emoji-cell[role='option'][tabindex='-1']",
        count: Shop::Tag::EMOJIS.size + 1
    end
  end
end
