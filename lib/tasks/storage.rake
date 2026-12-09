# frozen_string_literal: true

require "fileutils"
require "parallel"
require "set"

namespace :storage do
  desc "Copy attachments from local backup to storage directory (optional TENANT=name1,name2)"
  task restore: :environment do
    raise "Only run this task in dev!" unless Rails.env.development?

    Tenant.require_match!

    tenants = Tenant.all
    if ENV["TENANT"].present?
      puts "Restoring storage for: #{tenants.join(", ")}"
    else
      puts "Restoring storage for all tenants..."
    end

    backup_folder = Rails.app.creds.require(:backup_path) + "/storage"
    storage_folder = Rails.root.join("storage")

    # Only walk tenant folders in scope (full restore = all config tenants;
    # TENANT=… limits to those names and leaves other tenants' storage alone).
    backup_files = tenants.flat_map { |tenant|
      Dir.glob("#{backup_folder}/#{tenant}/**/*")
    }.reject { |file| File.directory?(file) }

    expected_paths = Parallel.map(backup_files) do |file|
      relative_path = file.sub("#{backup_folder}/", "")
      tenant, key = relative_path.split("/")
      first_two = key[0..1]
      next_two = key[2..3]

      target_path = File.join(storage_folder, tenant, first_two, next_two, key)
      unless File.exist?(target_path)
        FileUtils.mkdir_p(File.dirname(target_path))
        FileUtils.cp(file, target_path)
      end
      target_path
    end.to_set

    # Remove files in storage that don't exist in backup (only within scoped tenant folders)
    tenants.each do |tenant|
      tenant_storage = File.join(storage_folder, tenant)
      next unless File.directory?(tenant_storage)

      Dir.glob("#{tenant_storage}/**/*").each do |file|
        next if File.directory?(file)
        next if expected_paths.include?(file)

        FileUtils.rm(file)
      end

      # Clean up empty directories within tenant folder
      Dir.glob("#{tenant_storage}/**/*/").sort_by { |d| -d.length }.each do |dir|
        FileUtils.rmdir(dir) if Dir.empty?(dir)
      rescue Errno::ENOTEMPTY
        # Directory not empty, skip
      end
    end

    # Ensure the tenant shards are connected.
    require Rails.root.join("app/models/application_record")
    Parallel.each(tenants) do |tenant|
      Tenant.switch(tenant) do
        ActiveStorage::Blob.update_all(service_name: "tenant_disk")
      end
    end

    puts "Storage backups restored successfully."
  end

  desc "Clear all attachments for a tenant from object storage"
  task clear: :environment do
    tenant_name = ENV["TENANT"]
    raise "TENANT environment variable is required" if tenant_name.blank?

    puts "WARNING: This will permanently delete all files in 'csa-admin-storage/#{tenant_name}/'."
    puts "Type the tenant name '#{tenant_name}' to confirm:"
    confirmation = $stdin.gets.chomp

    unless confirmation == tenant_name
      puts "Confirmation failed. Aborting."
      exit 1
    end

    creds = Rails.application.credentials.dig(:object_store, :production)
    client = Aws::S3::Client.new(
      endpoint: creds[:endpoint],
      access_key_id: creds[:access_key_id],
      secret_access_key: creds[:secret_access_key],
      region: creds[:region] || "auto",
      request_checksum_calculation: "when_required",
      response_checksum_validation: "when_required"
    )
    bucket = Aws::S3::Bucket.new("csa-admin-storage", client: client)
    object_keys = bucket.objects(prefix: "#{tenant_name}/").map(&:key)
    total_count = object_keys.size

    if total_count.zero?
      puts "No objects found in '#{tenant_name}/'. Nothing to delete."
      exit 0
    end

    puts "\nFound #{total_count} objects to delete."
    puts "\nSample of objects:"
    object_keys.sample(10).each { |key| puts "  - #{key}" }

    puts "\nProceed with deletion? (Y/N)"
    final_confirmation = $stdin.gets.chomp

    unless final_confirmation.downcase == "y"
      puts "Aborted."
      exit 1
    end

    count = 0
    object_keys.each_slice(1000) do |batch|
      bucket.delete_objects(
        delete: { objects: batch.map { |key| { key: key } } }
      )
      count += batch.size
      print "\rDeleted #{count}/#{total_count} objects..."
    end

    puts "\nSuccessfully deleted #{count} objects from '#{tenant_name}/'."
  end

  desc "Ensure PDF logo variants exist in storage for all tenants (optional TENANT=name1,name2; dry-run unless CONFIRM=1)"
  task ensure_pdf_logo_variants: :environment do
    Tenant.require_match!
    confirm = ENV["CONFIRM"].in?(%w[1 true yes])

    puts confirm ? "Ensuring PDF logo variants..." : "Checking PDF logo variants (dry-run)..."

    Tenant.switch_each do |tenant|
      results = ensure_tenant_pdf_logo_variants(confirm: confirm)
      print_tenant_pdf_logo_variant_summary(tenant, results)
    end

    if confirm
      puts "Done."
    else
      puts "Re-run with CONFIRM=1 to create missing and repair stale PDF logo variants."
    end
  end
end

def ensure_tenant_pdf_logo_variants(confirm:)
  pdf_logo_attachments.map do |label, attachment|
    ensure_pdf_logo_variant(label, attachment, confirm: confirm)
  end
end

def pdf_logo_attachments
  org = Organization.first
  return [] unless org

  attachments = []
  attachments << [ "organization#logo", org.logo ] if org.logo.attached?
  org.invoice_logos_attachments.includes(:blob).each do |attachment|
    attachments << [ "organization#invoice_logos", attachment ]
  end
  PriceReduction.joins(:invoice_logo_attachment).includes(invoice_logo_attachment: :blob).find_each do |reduction|
    attachments << [ "price_reduction##{reduction.id}#invoice_logo", reduction.invoice_logo ]
  end
  attachments
end

def ensure_pdf_logo_variant(label, attachment, confirm:)
  blob = attachment.blob
  unless blob.service.exist?(blob.key)
    return { label: label, blob_id: blob.id, status: :missing_original }
  end

  variant = attachment.variant(:pdf)
  if variant.processed?
    if variant.image.attached? && variant.image.blob.service.exist?(variant.image.blob.key)
      { label: label, blob_id: blob.id, status: :ok }
    elsif confirm
      variant.destroy
      variant.blob.variant_records.reset
      attachment.variant(:pdf).processed
      { label: label, blob_id: blob.id, status: :repaired }
    else
      { label: label, blob_id: blob.id, status: :stale }
    end
  elsif confirm
    variant.processed
    { label: label, blob_id: blob.id, status: :created }
  else
    { label: label, blob_id: blob.id, status: :missing }
  end
rescue ActiveStorage::FileNotFoundError
  { label: label, blob_id: blob.id, status: :missing_original }
rescue CSAAdmin::UnprocessableUpload => e
  { label: label, blob_id: blob.id, status: :invalid, error: e.class.name }
end

def print_tenant_pdf_logo_variant_summary(tenant, results)
  if results.empty?
    puts "  #{tenant}: no logos"
    return
  end

  counts = results.group_by { |r| r[:status] }.transform_values(&:size)
  summary = %i[ok missing stale created repaired missing_original invalid]
    .filter_map { |status| "#{status}=#{counts[status]}" if counts[status] }
    .join(", ")
  puts "  #{tenant}: #{summary}"

  results.each do |result|
    next if result[:status] == :ok

    detail = result[:error] ? " (#{result[:error]})" : ""
    puts "    - #{result[:label]} (blob##{result[:blob_id]}): #{result[:status]}#{detail}"
  end
end
