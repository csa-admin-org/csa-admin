# frozen_string_literal: true

# Override cancel_link to include arrow-left icon inline
module ActiveAdmin
  class FormBuilder < ::Formtastic::FormBuilder
    def cancel_link(url = { action: "index" }, html_options = {}, li_attrs = {})
      li_attrs[:class] ||= "action cancel"
      html_options[:class] ||= "cancel-link"
      li_content = template.link_to(url, **html_options) do
        template.icon("arrow-left", class: "icon-5") +
          I18n.t("active_admin.cancel")
      end
      template.content_tag(:li, li_content, li_attrs)
    end

    private

    # Use <button> instead of <input type="submit"> so we can include icon HTML
    def default_action_type(method, options = {})
      case method
      when :submit then :button
      when :reset  then :button
      when :cancel then :link
      else method
      end
    end
  end
end

# Override SemanticInputsProxy to support icon:, action:, collapsible:, and collapsed: on f.inputs.
# Usage: f.inputs "Title", icon: "icon-name", action: handbook_icon_link(...), collapsible: true, collapsed: true do ... end
ActiveAdmin::Views::SemanticInputsProxy.class_eval do
  def build(form_builder, *args, &block)
    html_options = args.extract_options!
    html_options[:class] ||= "inputs"
    legend = args.shift if args.first.is_a?(::String)
    legend = html_options.delete(:name) if html_options.key?(:name)
    icon_name = html_options.delete(:icon)
    action = html_options.delete(:action)
    collapsible = html_options.delete(:collapsible)
    collapsed = html_options.delete(:collapsed)
    raise ArgumentError, "f.inputs icon: requires a title" if icon_name && !legend
    raise ArgumentError, "f.inputs collapsible: requires a title" if collapsible && !legend
    raise ArgumentError, "f.inputs collapsed: requires collapsible: true" if !collapsed.nil? && !collapsible

    action_html = action.present? ? helpers.tag.li(action, class: "panel-actions") : ""

    if collapsible
      html_options[:class] = "#{html_options[:class]} is-collapsible"
      title_html = title_content(legend, icon_name)
      chevron_html = helpers.content_tag(:span, helpers.icon("chevron-right", class: "icon-5"), class: "fieldset-chevron", aria: { hidden: true })
      summary_tag = helpers.content_tag(:summary, title_html + chevron_html, class: "fieldset-title")
      open_attr = collapsed ? "" : " open"
      fieldset_attrs = helpers.tag.attributes html_options
      @opening_tag = "<fieldset #{fieldset_attrs}><details class=\"fieldset-details\"#{open_attr}>#{summary_tag}<div class=\"fieldset-body\"><ol>#{action_html}"
      @closing_tag = "</ol></div></details></fieldset>"
    else
      legend_tag = legend ? helpers.content_tag(:legend, title_content(legend, icon_name), class: "fieldset-title") : ""
      fieldset_attrs = helpers.tag.attributes html_options
      @opening_tag = "<fieldset #{fieldset_attrs}>#{legend_tag}<ol>#{action_html}"
      @closing_tag = "</ol></fieldset>"
    end

    super(*(args << html_options), &block)
  end

  private

  def title_content(legend, icon_name)
    return legend unless icon_name

    helpers.content_tag(:span, helpers.icon(icon_name, class: "icon-5"), class: "fieldset-title-icon") +
      helpers.content_tag(:span, legend)
  end
end

# Override ButtonAction to render submit buttons with a check icon.
# Pass `icon: "send-horizontal"` (or any icon name) to f.action to customize.
Formtastic::Actions::ButtonAction.class_eval do
  def to_html
    icon_name = options[:icon] || "check"
    wrapper do
      template.form_submit_tag(text, icon: icon_name, icon_class: options[:icon_class], **button_html)
    end
  end
end
