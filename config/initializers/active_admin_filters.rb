# frozen_string_literal: true

# Add filters stimulus controller for live fitlering
ActiveAdmin.before_load do |app|
  module ActiveAdmin
    module Filters
      module ResourceExtension
        def filters_sidebar_section
          name = :filters
          ActiveAdmin::SidebarSection.new name, only: :index, if: -> { active_admin_config.filters.any? } do
            h3 I18n.t("active_admin.sidebars.#{name}", default: name.to_s.titlecase), class: "filters-form-title"
            active_admin_filters_form_for assigns[:search], active_admin_config.filters,
              data: {
                controller: "filters",
                action: "change->filters#submit"
              }
          end
        end
      end
    end
  end
end

# Date filters are a pair of inputs that both read yyyy-mm-dd. Name each one.
ActiveAdmin::Inputs::Filters::DateRangeInput.class_eval do
  def to_html
    input_wrapping do
      group_label_id = "#{object_name}_#{method}_label"
      group_label = render_label? ? builder.template.tag.span(label_text, id: group_label_id, class: "label") : "".html_safe
      group_attrs = { class: "filters-form-input-group", role: "group" }
      group_attrs[:aria] = { labelledby: group_label_id } if render_label?

      builder.template.safe_join([
        group_label,
        builder.template.tag.div(**group_attrs) do
          builder.template.safe_join([
            labeled_date_field(gt_input_name, gt_input_placeholder),
            labeled_date_field(lt_input_name, lt_input_placeholder)
          ])
        end
      ])
    end
  end

  def labeled_date_field(input_name, caption)
    options = input_html_options_for(input_name, caption)
    field_id = "#{object_name}_#{input_name}"
    options[:id] = field_id

    builder.template.tag.div(class: "filters-form-range") do
      builder.template.label_tag(field_id, caption, class: "filters-form-range-label") +
        builder.date_field(input_name, options)
    end
  end
end
