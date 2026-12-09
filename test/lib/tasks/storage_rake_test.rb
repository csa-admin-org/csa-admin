# frozen_string_literal: true

require "test_helper"
require "minitest/mock"
require "rake"
require "tmpdir"

class StorageRakeTest < ActiveSupport::TestCase
  setup do
    Rails.application.load_tasks unless Rake::Task.task_defined?("storage:restore")
    Rake::Task["storage:restore"].reenable
    Rake::Task["storage:ensure_pdf_logo_variants"].reenable
  end

  test "restore keeps copied backup files and removes stale files" do
    Dir.mktmpdir do |dir|
      root = Pathname(dir)
      backup_path = root.join("backup")
      keys = %w[abcdefgh12345678 efghijkl12345678]
      create_backup_files(backup_path, keys)
      stale_file = create_stale_file(root)
      create_application_record_stub(root)

      out, = run_restore(root, backup_path)

      assert_includes out, "Restoring storage for all tenants..."
      keys.each do |key|
        assert_equal key, restored_file(root, key).binread
      end
      assert_not stale_file.exist?
    end
  end

  test "restore reports selected tenants" do
    Dir.mktmpdir do |dir|
      root = Pathname(dir)
      backup_path = root.join("backup")
      create_application_record_stub(root)

      out, = run_restore(root, backup_path, tenant: "acme,demo", tenants: %w[acme demo])

      assert_includes out, "Restoring storage for: acme, demo"
    end
  end

  test "ensure_pdf_logo_variants dry-run reports missing and stale variants without modifying storage" do
    attach_org_logo
    attach_invoice_logo
    reduction = create_reduction_with_logo

    stale_variant = Current.org.logo.variant(:pdf).processed
    stale_blob = stale_variant.image.blob
    stale_blob.service.delete(stale_blob.key)

    out, = run_ensure_pdf_logo_variants

    assert_includes out, "Checking PDF logo variants (dry-run)..."
    assert_includes out, "acme: missing=2, stale=1"
    assert_includes out, "organization#logo (blob##{Current.org.logo.blob.id}): stale"
    assert_includes out, "organization#invoice_logos (blob##{Current.org.invoice_logos.first.blob.id}): missing"
    assert_includes out, "price_reduction##{reduction.id}#invoice_logo (blob##{reduction.invoice_logo.blob.id}): missing"
    assert_includes out, "Re-run with CONFIRM=1"

    assert_not Current.org.invoice_logos.first.variant(:pdf).processed?
    assert_not reduction.invoice_logo.variant(:pdf).processed?
    assert_equal stale_blob.id, Current.org.logo.variant(:pdf).image.blob.id
    assert_not stale_blob.service.exist?(stale_blob.key)
  end

  test "ensure_pdf_logo_variants with CONFIRM=1 creates missing variants, repairs stale ones, and is safe to rerun" do
    attach_org_logo
    attach_invoice_logo
    reduction = create_reduction_with_logo

    stale_variant = Current.org.logo.variant(:pdf).processed
    stale_blob = stale_variant.image.blob
    stale_blob.service.delete(stale_blob.key)

    out = nil
    assert_enqueued_with(job: ActiveStorage::PurgeJob) do
      out, = run_ensure_pdf_logo_variants(confirm: "1")
    end

    assert_includes out, "Ensuring PDF logo variants..."
    assert_includes out, "acme: created=2, repaired=1"
    assert_includes out, "organization#logo (blob##{Current.org.logo.blob.id}): repaired"
    assert_includes out, "organization#invoice_logos (blob##{Current.org.invoice_logos.first.blob.id}): created"
    assert_includes out, "price_reduction##{reduction.id}#invoice_logo (blob##{reduction.invoice_logo.blob.id}): created"
    assert_includes out, "Done."

    org_variant = Current.org.logo.variant(:pdf)
    assert org_variant.processed?
    assert_not_equal stale_blob.id, org_variant.image.blob.id
    assert org_variant.image.blob.service.exist?(org_variant.image.blob.key)
    assert_not_equal File.binread(Rails.root.join("app/assets/images/logo.png")), org_variant.download

    invoice_variant = Current.org.invoice_logos.first.variant(:pdf)
    assert invoice_variant.processed?
    assert invoice_variant.image.blob.service.exist?(invoice_variant.image.blob.key)

    reduction_variant = reduction.invoice_logo.variant(:pdf)
    assert reduction_variant.processed?
    assert reduction_variant.image.blob.service.exist?(reduction_variant.image.blob.key)

    Rake::Task["storage:ensure_pdf_logo_variants"].reenable
    rerun_out = nil
    assert_no_enqueued_jobs only: [ ActiveStorage::PurgeJob, ActiveStorage::TransformJob ] do
      rerun_out, = run_ensure_pdf_logo_variants(confirm: "1")
    end
    assert_includes rerun_out, "acme: ok=3"
  end

  test "ensure_pdf_logo_variants reports missing original logo files without crashing or substituting default logo" do
    attach_org_logo
    attach_invoice_logo
    Current.org.logo.blob.service.delete(Current.org.logo.blob.key)

    out, = run_ensure_pdf_logo_variants(confirm: "1")

    assert_includes out, "acme: created=1, missing_original=1"
    assert_includes out, "organization#logo (blob##{Current.org.logo.blob.id}): missing_original"
    assert_not Current.org.logo.variant(:pdf).processed?
    assert Current.org.invoice_logos.first.variant(:pdf).processed?
  end

  test "ensure_pdf_logo_variants reports unprocessable uploads without crashing" do
    attach_org_logo
    Current.org.invoice_logos.attach(
      io: StringIO.new("not a valid png"),
      filename: "corrupt.png",
      content_type: "image/png")

    out, = run_ensure_pdf_logo_variants(confirm: "1")

    assert_includes out, "acme: created=1, invalid=1"
    assert_includes out, "organization#invoice_logos (blob##{Current.org.invoice_logos.first.blob.id}): invalid (CSAAdmin::UnprocessableUpload)"
    assert Current.org.logo.variant(:pdf).processed?
  end

  test "ensure_pdf_logo_variants prints no logos when tenant has none attached" do
    out, = run_ensure_pdf_logo_variants

    assert_includes out, "acme: no logos"
  end

  test "ensure_pdf_logo_variants raises when TENANT does not match any configured tenant" do
    with_env("TENANT" => "unknown_tenant") do
      assert_raises(RuntimeError) do
        capture_io { Rake::Task["storage:ensure_pdf_logo_variants"].invoke }
      end
    end
  end

  private

  def attach_org_logo
    Current.org.logo.attach(
      io: file_fixture("logo-valid.png").open,
      filename: "logo.png",
      content_type: "image/png")
    Current.org.save!
  end

  def attach_invoice_logo
    Current.org.invoice_logos.attach(
      io: file_fixture("logo.png").open,
      filename: "footer.png",
      content_type: "image/png")
  end

  def create_reduction_with_logo
    reduction = PriceReduction.create!(names: { "en" => "Partner" }, percentage: 10)
    reduction.invoice_logo.attach(
      io: file_fixture("logo-not-square.png").open,
      filename: "partner.png",
      content_type: "image/png")
    reduction
  end

  def run_ensure_pdf_logo_variants(confirm: nil, tenant: nil)
    with_env("CONFIRM" => confirm, "TENANT" => tenant) do
      Tenant.stub(:switch_each, ->(&block) { block.call("acme") }) do
        capture_io { Rake::Task["storage:ensure_pdf_logo_variants"].invoke }
      end
    end
  end

  def create_backup_files(backup_path, keys)
    keys.each do |key|
      file = backup_path.join("storage/acme", key)
      FileUtils.mkdir_p(file.dirname)
      file.binwrite(key)
    end
  end

  def create_stale_file(root)
    file = root.join("storage/acme/st/al/stale")
    FileUtils.mkdir_p(file.dirname)
    file.binwrite("stale")
    file
  end

  def create_application_record_stub(root)
    file = root.join("app/models/application_record.rb")
    FileUtils.mkdir_p(file.dirname)
    file.write("# frozen_string_literal: true\n")
  end

  def run_restore(root, backup_path, tenant: nil, tenants: [ "acme" ])
    with_env("BACKUP_PATH" => backup_path.to_s, "TENANT" => tenant) do
      with_rails_env("development") do
        Rails.stub(:root, root) do
          Tenant.stub(:all, tenants) do
            Tenant.stub(:switch, ->(_tenant, &block) { block.call }) do
              ActiveStorage::Blob.stub(:update_all, nil) do
                capture_io { Rake::Task["storage:restore"].invoke }
              end
            end
          end
        end
      end
    end
  end

  def restored_file(root, key)
    root.join("storage/acme", key[0..1], key[2..3], key)
  end
end
