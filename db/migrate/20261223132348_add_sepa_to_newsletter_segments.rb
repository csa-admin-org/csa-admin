# frozen_string_literal: true

class AddSEPAToNewsletterSegments < ActiveRecord::Migration[8.2]
  def change
    add_column :newsletter_segments, :sepa, :boolean
  end
end
