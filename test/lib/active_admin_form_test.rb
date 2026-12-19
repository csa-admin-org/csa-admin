# frozen_string_literal: true

require "test_helper"

class ActiveAdminFormTest < ActionView::TestCase
  helper IconsHelper

  test "renders a collapsed collapsible fieldset with icon, chevron, and body" do
    html = render_inputs("Availability", icon: "calendar-range", collapsible: true, collapsed: true) do
      "<li>Field</li>".html_safe
    end
    doc = Nokogiri::HTML5.fragment(html)

    assert doc.at_css("fieldset.inputs.is-collapsible")
    details = doc.at_css("fieldset.inputs.is-collapsible > details.fieldset-details")
    assert details
    assert_nil details["open"]

    summary = details.at_css("> summary.fieldset-title")
    assert summary
    assert summary.at_css(".fieldset-title-icon svg")
    assert_equal "Availability", summary.text.strip
    assert summary.at_css(".fieldset-chevron[aria-hidden='true'] svg")

    assert_equal "Field", details.at_css("> .fieldset-body > ol > li")&.text
  end

  test "renders collapsible fieldset open by default and when collapsed is false" do
    [ {}, { collapsed: false } ].each do |extra|
      html = render_inputs("Availability", collapsible: true, **extra) { }
      doc = Nokogiri::HTML5.fragment(html)

      assert doc.at_css("fieldset.inputs.is-collapsible > details.fieldset-details[open]")
    end
  end

  test "places action inside fieldset body when collapsible" do
    action = link_to("Docs", "/docs")
    html = render_inputs("Availability", collapsible: true, action: action) { }
    doc = Nokogiri::HTML5.fragment(html)

    assert_nil doc.at_css("summary .panel-actions")
    assert_equal "Docs", doc.at_css(".fieldset-body > ol > li.panel-actions a")&.text
  end

  test "keeps non-collapsible fieldsets unchanged" do
    html = render_inputs("Details", icon: "notebook-text") do
      "<li>Name</li>".html_safe
    end
    doc = Nokogiri::HTML5.fragment(html)

    assert doc.at_css("fieldset.inputs")
    assert_nil doc.at_css("fieldset.is-collapsible")
    assert_nil doc.at_css("details")
    assert_equal "Details", doc.at_css("fieldset.inputs > legend.fieldset-title")&.text&.strip
    assert_equal "Name", doc.at_css("fieldset.inputs > ol > li")&.text
  end

  test "raises when collapsible is missing a title" do
    assert_raises(ArgumentError) do
      render_inputs(collapsible: true) { }
    end
  end

  test "raises when collapsed is passed without collapsible" do
    [ true, false ].each do |collapsed|
      assert_raises(ArgumentError) do
        render_inputs("Availability", collapsed: collapsed) { }
      end
    end
  end

  private

  def render_inputs(*args, **options, &block)
    context = Arbre::Context.new({}, view)
    form = ActiveAdmin::Views::ActiveAdminForm.new(context)
    form.build(BasketSize.new, url: "/basket_sizes") do |f|
      f.inputs(*args, **options) do
        block&.call
      end
    end
    context.to_s
  end
end
