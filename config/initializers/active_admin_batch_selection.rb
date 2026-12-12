# frozen_string_literal: true

ActiveAdmin.after_load do
  ActiveAdmin::BatchActions::ResourceSelectionToggleCell.class_eval do
    def build(label_text = "")
      accessible_name = label_text.presence || I18n.t("active_admin.batch_actions.select_all")
      label(class: "batch-actions-selection-label") do
        input type: "checkbox",
          id: "collection_selection_toggle_all",
          name: "collection_selection_toggle_all",
          class: "batch-actions-toggle-all",
          aria: { label: accessible_name }
        text_node label_text if label_text.present?
      end
    end
  end

  ActiveAdmin::BatchActions::ResourceSelectionCell.class_eval do
    def build(resource)
      accessible_name = I18n.t(
        "active_admin.batch_actions.select_resource",
        model: resource.class.model_name.human
      )
      label(class: "batch-actions-selection-label") do
        input type: "checkbox",
          id: "batch_action_item_#{resource.id}",
          value: resource.id,
          class: "batch-actions-resource-selection",
          name: "collection_selection[]",
          aria: { label: accessible_name }
      end
    end
  end
end
