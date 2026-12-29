# frozen_string_literal: true

class AddReopenedAtAndSEPAUploadEnqueuedAtToInvoices < ActiveRecord::Migration[8.2]
  def change
    add_column :invoices, :reopened_at, :datetime
    add_column :invoices, :sepa_direct_debit_order_upload_enqueued_at, :datetime
  end
end
