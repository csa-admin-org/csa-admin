# frozen_string_literal: true

module Pane
  extend ActiveSupport::Concern

  def build(*args)
    options = args.extract_options!
    icon_name = args.empty? ? default_icon : args.first
    action = options.delete(:action) if options.key?(:action)
    add_class options.delete(:class) if options.key?(:class)
    super(options)
    add_class pane_class
    if icon_name.present?
      span(class: "#{pane_class}-icon") { icon(icon_name) }
    end
    contents = span
    span(class: "#{pane_class}-action") { action } if action
    @contents = contents
  end

  def add_child(child)
    if @contents
      @contents << child
    else
      super
    end
  end

  def children?
    @contents.children?
  end
end
