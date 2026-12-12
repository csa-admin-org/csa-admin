# frozen_string_literal: true

require "test_helper"

class TooltipHelperTest < ActionView::TestCase
  include TooltipHelper

  def icon(_name, **)
    tag.svg(class: "icon", aria: { hidden: true })
  end

  test "hover tooltip is described by its text and is not a button" do
    fragment = Nokogiri::HTML5.fragment(tooltip("note", "Details"))

    trigger = fragment.at_css("span.tooltip-trigger")
    assert_not_nil trigger
    assert_equal "0", trigger["tabindex"]
    assert_nil trigger["role"]
    assert_equal "tooltip-note", trigger["aria-describedby"]
    assert_includes trigger["data-action"], "keydown.esc->tooltip#hide"

    tip = fragment.at_css("#tooltip-note[role='tooltip']")
    assert_not_nil tip
    assert_equal "Details", tip.text.strip
  end

  test "hover tooltip supports a custom block and trigger class" do
    fragment = Nokogiri::HTML5.fragment(
      tooltip("blocked", "Cannot be deleted", trigger_class: "is-unavailable") do
        icon("trash") + tag.span("Delete", class: "sr-only")
      end
    )

    trigger = fragment.at_css("span.tooltip-trigger.is-unavailable")
    assert_not_nil trigger
    assert_equal "Delete", trigger.at_css(".sr-only")&.text
    assert_equal "tooltip-blocked", trigger["aria-describedby"]
  end

  test "popover content is a non-modal dialog with a named button trigger" do
    fragment = Nokogiri::HTML5.fragment(
      popover("menu", label: "Menu", hover: true) { tag.button("Delete", type: "button") }
    )

    trigger = fragment.at_css("button.tooltip-trigger.is-clickable")
    assert_not_nil trigger
    assert_equal "button", trigger["type"]
    assert_equal "popover-menu-trigger", trigger["id"]
    assert_equal "Menu", trigger["aria-label"]
    assert_equal "popover-menu", trigger["aria-controls"]
    assert_equal "false", trigger["aria-expanded"]
    assert_equal "dialog", trigger["aria-haspopup"]
    assert_includes trigger["data-action"], "click->tooltip#toggle"
    assert_includes trigger["data-action"], "mouseenter->tooltip#preview"

    dialog = fragment.at_css("div#popover-menu[role='dialog']")
    assert_not_nil dialog
    assert_equal "false", dialog["aria-modal"]
    assert_equal "popover-menu-trigger", dialog["aria-labelledby"]
    assert_includes dialog["data-action"], "mouseenter->tooltip#cancelHidePreview"
    assert_nil fragment.at_css("[role='tooltip']")
    assert_equal "Delete", dialog.at_css("button")&.text
  end
end
