# frozen_string_literal: true

class AddDisplayInDeliverySheetsToBasketComplements < ActiveRecord::Migration[8.2]
  def change
    add_column :basket_complements, :display_in_delivery_sheets, :boolean, default: true, null: false
  end
end
