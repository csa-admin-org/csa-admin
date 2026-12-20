# frozen_string_literal: true

class DropFeatureFlagsFromOrganizations < ActiveRecord::Migration[8.2]
  def up
    remove_check_constraint :organizations, name: "organizations_feature_flags_is_array"
    remove_column :organizations, :feature_flags
  end

  def down
    add_column :organizations, :feature_flags, :json, default: [], null: false
    add_check_constraint :organizations, "JSON_TYPE(feature_flags) = 'array'",
      name: "organizations_feature_flags_is_array"
  end
end
