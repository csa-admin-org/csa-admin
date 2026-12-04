# frozen_string_literal: true

class InfoPane < ActiveAdmin::Component
  include Pane

  builder_method :info_pane

  private

  def pane_class = "admin-info-pane"
  def default_icon = "info"
end
