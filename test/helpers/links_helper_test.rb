# frozen_string_literal: true

require "test_helper"

class LinksHelperTest < ActionView::TestCase
  include LinksHelper

  def icon(name, **)
    tag.svg(class: name)
  end

  test "action_link adds noopener and noreferrer on a new tab" do
    html = action_link("CSV", "/export.csv", target: "_blank")

    assert_includes html, 'target="_blank"'
    assert_includes html, 'rel="noopener noreferrer"'
  end

  test "action_link leaves same-tab links unchanged" do
    html = action_link("Edit", "/edit")

    assert_not_includes html, "noopener"
    assert_not_includes html, 'target="_blank"'
  end

  test "action_link keeps an existing rel token without duplicating noopener" do
    html = action_link("CSV", "/export.csv", target: "_blank", rel: "nofollow noopener")

    assert_includes html, 'rel="nofollow noopener noreferrer"'
  end

  test "icon_file_link adds noopener and noreferrer on a new tab" do
    html = icon_file_link(:pdf, "/file.pdf", target: "_blank")

    assert_includes html, 'target="_blank"'
    assert_includes html, 'rel="noopener noreferrer"'
  end
end
