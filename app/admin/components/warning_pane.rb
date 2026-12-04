# frozen_string_literal: true

class WarningPane < ActiveAdmin::Component
  include Pane

  builder_method :warning_pane

  private

  def pane_class = "admin-warning-pane"
  def default_icon = "triangle-alert"
end
