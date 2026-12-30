# frozen_string_literal: true

class AddMemberFormBasketQuantityToOrganizationsAndWaitingBasketQuantityToMembers < ActiveRecord::Migration[8.2]
  def change
    add_column :organizations, :member_form_basket_quantity, :boolean, default: false, null: false
    add_column :members, :waiting_basket_quantity, :integer
  end
end
