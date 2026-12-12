# frozen_string_literal: true

module ActiveAdmin::SidebarHelper
  def number_line(title, count, bold: true, border_top: false)
    content_tag :div, class: "cluster is-spread#{ " number-line-rule" if border_top }" do
      content_tag(:span, title) +
        content_tag(:span, count, class: "tabular-nums #{"font-bold" if bold}")
    end
  end

  def active_filters_count
    q = params[:q]
    return 0 unless q.respond_to?(:each)

    hash = q.is_a?(ActionController::Parameters) ? q.to_unsafe_h : q.to_h
    hash
      .reject { |_, v| v.is_a?(Array) ? v.all?(&:blank?) : v.blank? }
      .keys
      .map { |k| k.to_s.sub(/_(?:gteq|lteq)\z/, "") }
      .uniq
      .size
  end
end
