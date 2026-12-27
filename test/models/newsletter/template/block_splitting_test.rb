# frozen_string_literal: true

require "test_helper"

class Newsletter::Template::BlockSplittingTest < ActiveSupport::TestCase
  test "splits structured multi-locale contents into header, ordered body blocks, and footer" do
    specs, fallback = Newsletter::Template.split_blocks(
      "en" => <<~LIQUID,
        <p>Header EN</p>
        {% content id: "intro", title: "News", public: true %}
          <p>Default EN</p>
        {% endcontent %}
        <p>Middle EN</p>
        {% content id: "events" %}{% endcontent %}
        <p>Footer EN</p>
      LIQUID
      "fr" => <<~LIQUID
        <p>Header FR</p>
        {% content id: "intro", title: "Nouvelles", public: true %}
          <p>Default FR</p>
        {% endcontent %}
        <p>Middle FR</p>
        {% content id: "events" %}{% endcontent %}
        <p>Footer FR</p>
      LIQUID
    )

    assert_not fallback
    assert_equal %w[header body body body footer], specs.map { |s| s[:role] }
    assert_equal [ 0, 0, 1, 2, 0 ], specs.map { |s| s[:position] }
    assert_equal [ nil, "intro", nil, "events", nil ], specs.map { |s| s[:block_id] }
    assert_equal({ "en" => "News", "fr" => "Nouvelles" }, specs[1][:titles])
    assert specs[1][:public_content]
    assert_equal({ "en" => "<p>Default EN</p>", "fr" => "<p>Default FR</p>" }, specs[1][:contents])
    assert_equal({}, specs[3][:contents])
    assert_equal({ "en" => "<p>Footer EN</p>", "fr" => "<p>Footer FR</p>" }, specs[4][:contents])
  end

  test "returns empty specs for blank contents" do
    assert_equal [ [], false ], Newsletter::Template.split_blocks(nil)
    assert_equal [ [], false ], Newsletter::Template.split_blocks("en" => "   ")
  end

  test "falls back to single static block when content tag is nested inside HTML or locales diverge" do
    nested_specs, nested_fallback = Newsletter::Template.split_blocks(
      "en" => '<table><tr><td>{% content id: "wrapped" %}{% endcontent %}</td></tr></table>'
    )

    assert nested_fallback
    assert_equal 1, nested_specs.size
    assert_equal "body", nested_specs.first[:role]
    assert_nil nested_specs.first[:block_id]

    diverged_specs, diverged_fallback = Newsletter::Template.split_blocks(
      "en" => '{% content id: "intro" %}{% endcontent %}',
      "fr" => '{% content id: "other" %}{% endcontent %}'
    )

    assert diverged_fallback
    assert_equal 1, diverged_specs.size
    assert_nil diverged_specs.first[:block_id]

    duplicate_specs, duplicate_fallback = Newsletter::Template.split_blocks(
      "en" => '{% content id: "dup" %}{% endcontent %}{% content id: "dup" %}{% endcontent %}'
    )

    assert duplicate_fallback
    assert_equal 1, duplicate_specs.size
    assert_nil duplicate_specs.first[:block_id]
  end

  test "splits freeform-only contents into a single static body block without fallback" do
    specs, fallback = Newsletter::Template.split_blocks("en" => "<p>Static only</p>")

    assert_not fallback
    assert_equal 1, specs.size
    assert_equal "body", specs.first[:role]
    assert_nil specs.first[:block_id]
    assert_equal({ "en" => "<p>Static only</p>" }, specs.first[:contents])
  end

  test "splits default newsletter templates without fallback" do
    Newsletter::Template::DEFAULTS.each do |key|
      contents = Organization.languages.index_with { |l|
        LiquidErb.render("newsletter_templates/#{key}", locale: l)
      }
      specs, fallback = Newsletter::Template.split_blocks(contents)

      assert_not fallback, "Expected default template #{key} to split cleanly"
      assert_predicate specs, :any?
    end
  end
end
