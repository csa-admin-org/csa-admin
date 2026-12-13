# frozen_string_literal: true

require "test_helper"

class ActiveAdminMenuRenderCacheTest < ActiveSupport::TestCase
  test "label and url procs run once per view" do
    labels = 0
    urls = 0
    item = ActiveAdmin::MenuItem.new(
      id: "baskets",
      label: -> {
        labels += 1
        "Baskets"
      },
      url: -> {
        urls += 1
        "/baskets"
      })
    view = Object.new
    other = Object.new

    assert_equal "Baskets", item.label(view)
    assert_equal "Baskets", item.label(view)
    assert_equal "/baskets", item.url(view)
    assert_equal "/baskets", item.url(view)
    assert_equal "Baskets", item.label(other)

    assert_equal 2, labels
    assert_equal 1, urls
  end

  test "items are filtered once per view" do
    calls = 0
    menu = ActiveAdmin::Menu.new
    menu.add(id: "one", label: "One", url: "/one", priority: 1, if: -> { calls += 1 })
    view = Object.new
    other = Object.new

    assert_equal [ "one" ], menu.items(view).map(&:id)
    assert_equal [ "one" ], menu.items(view).map(&:id)
    assert_equal [ "one" ], menu.items(other).map(&:id)

    assert_equal 2, calls
  end

  test "a nil url is remembered" do
    calls = 0
    item = ActiveAdmin::MenuItem.new(id: "empty", label: "Empty", url: -> {
      calls += 1
      nil
    })
    view = Object.new

    assert_nil item.url(view)
    assert_nil item.url(view)

    assert_equal 1, calls
  end
end
