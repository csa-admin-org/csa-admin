# frozen_string_literal: true

require "test_helper"

class ActiveAdminConcernsReloadingTest < ActiveSupport::TestCase
  setup do
    ActiveAdmin.application.load! unless ActiveAdmin.application.loaded?
  end

  test "admin concerns are not a Zeitwerk root" do
    concerns = File.expand_path("app/admin/concerns", Rails.root)

    refute_includes ActiveSupport::Dependencies.autoload_paths.map { |path| File.expand_path(path) }, concerns
    refute_includes Rails.autoloaders.main.dirs.map { |path| File.expand_path(path) }, concerns
  end

  test "reloading pane files keeps one info icon" do
    pane = Pane
    assert_equal 1, pane_ancestors(InfoPane)
    assert_equal 1, pane_ancestors(WarningPane)
    assert_equal 1, info_icons

    load Rails.root.join("app/admin/concerns/pane.rb")
    load Rails.root.join("app/admin/components/info_pane.rb")
    load Rails.root.join("app/admin/components/warning_pane.rb")

    assert_same pane, Pane
    assert_equal 1, pane_ancestors(InfoPane)
    assert_equal 1, pane_ancestors(WarningPane)
    assert_equal 1, info_icons
    assert_equal 1, warning_icons
  end

  private

  def pane_ancestors(component)
    component.ancestors.count { |mod| mod.name == "Pane" }
  end

  def info_icons
    pane_icons { info_pane { text_node "Hello" } }
  end

  def warning_icons
    pane_icons { warning_pane { text_node "Hello" } }
  end

  def pane_icons(&block)
    Arbre::Context.new({}, ApplicationController.helpers, &block).to_s.scan("<svg").size
  end
end
