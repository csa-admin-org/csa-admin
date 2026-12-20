# frozen_string_literal: true

class ConvertLiquidTemplatesToLexxy < ActiveRecord::Migration[8.2]
  disable_ddl_transaction!

  def up
    unless table_exists?(:newsletter_template_blocks)
      create_table :newsletter_template_blocks do |t|
        t.references :newsletter_template, null: false, foreign_key: true
        t.string :role, null: false, default: "body"
        t.integer :position, null: false, default: 0
        t.string :block_id
        t.json :titles, null: false, default: {}
        t.boolean :public_content, null: false, default: false
        t.timestamps
      end

      add_index :newsletter_template_blocks, [ :newsletter_template_id, :block_id ],
        unique: true,
        where: "block_id IS NOT NULL",
        name: "index_newsletter_template_blocks_on_template_and_block_id"
      add_index :newsletter_template_blocks, [ :newsletter_template_id, :role, :position ],
        name: "index_newsletter_template_blocks_on_template_role_position"
    end

    unless index_exists?(:newsletter_template_blocks, [ :newsletter_template_id, :role ],
        name: "index_newsletter_template_blocks_on_template_and_edge_role")
      add_index :newsletter_template_blocks, [ :newsletter_template_id, :role ],
        unique: true,
        where: "role IN ('header', 'footer')",
        name: "index_newsletter_template_blocks_on_template_and_edge_role"
    end

    tenant = connection.pool.db_config.name
    unless Tenant.exists?(tenant)
      raise "Refusing to convert or drop template contents on '#{tenant}': " \
        "tenant is not in Tenant.all (unset ENV['TENANT'] before migrating)"
    end

    result = Tenant.switch(tenant) do
      Liquid::TemplateConverter.convert_current_tenant!(dry_run: false, io: $stdout)
    end
    raise "Template conversion failed for '#{tenant}': #{result.errors.inspect}" if result.errors.any?

    if column_exists?(:mail_templates, :contents)
      remove_column :mail_templates, :contents
      MailTemplate.reset_column_information
    end

    if column_exists?(:newsletter_templates, :contents)
      remove_column :newsletter_templates, :contents
      Newsletter::Template.reset_column_information
    end
  end

  def down
    raise ActiveRecord::IrreversibleMigration,
      "Irreversible data normalization; rolling back requires restoring from a database backup."
  end
end
