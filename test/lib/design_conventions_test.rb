# frozen_string_literal: true

require "test_helper"

class DesignConventionsTest < ActiveSupport::TestCase
  EXEMPT_ICONS = %w[logo.svg].freeze

  test "all icon SVGs are 24x24, stroke-width 1.5, with no class attribute" do
    violations = Dir[Rails.root.join("app/assets/images/icons/*.svg")].sort.flat_map do |path|
      name = File.basename(path)
      next [] if EXEMPT_ICONS.include?(name)

      svg = File.read(path)
      issues = []
      issues << "missing width=\"24\" height=\"24\"" unless svg.include?('width="24"') && svg.include?('height="24"')
      issues << "missing stroke-width=\"1.5\"" unless svg.include?('stroke-width="1.5"')
      issues << "unexpected class attribute" if svg.match?(/\bclass=/)
      issues.map { |issue| "#{name}: #{issue}" }
    end

    assert_empty violations, violations.join("\n")
  end

  test "f.inputs raises ArgumentError when icon: is given without a title" do
    proxy = ActiveAdmin::Views::SemanticInputsProxy.allocate
    error = assert_raises(ArgumentError) do
      proxy.build(Object.new, icon: "users") { }
    end

    assert_equal "f.inputs icon: requires a title", error.message
  end
end
