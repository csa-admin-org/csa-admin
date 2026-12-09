# frozen_string_literal: true

require "test_helper"

class Organization::LogoTest < ActiveSupport::TestCase
  test "accepts a valid square PNG logo" do
    Current.org.logo.attach(
      io: file_fixture("logo-valid.png").open,
      filename: "logo.png",
      content_type: "image/png")

    assert Current.org.valid?
  end

  test "accepts a valid square JPEG logo" do
    Current.org.logo.attach(
      io: file_fixture("logo-valid.png").open,
      filename: "logo.jpg",
      content_type: "image/jpeg")

    assert Current.org.valid?
  end

  test "rejects non-image content type" do
    Current.org.logo.attach(
      io: file_fixture("invoice.pdf").open,
      filename: "logo.pdf",
      content_type: "application/pdf")

    assert_not Current.org.valid?
    assert_includes Current.org.errors[:logo], "must be a PNG or JPEG image"
  end

  test "rejects logo heavier than 400 KB" do
    Current.org.logo.attach(
      io: StringIO.new("x" * (400.kilobytes + 1)),
      filename: "big.png",
      content_type: "image/png")

    assert_not Current.org.valid?
    assert_includes Current.org.errors[:logo], "must be less than 400 KB"
  end

  test "rejects non-square logo" do
    Current.org.logo.attach(
      io: file_fixture("logo-not-square.png").open,
      filename: "logo.png",
      content_type: "image/png")

    assert_not Current.org.valid?
    assert_includes Current.org.errors[:logo], "must be square"
  end

  test "rejects logo smaller than 512x512" do
    Current.org.logo.attach(
      io: file_fixture("logo-too-small.png").open,
      filename: "logo.png",
      content_type: "image/png")

    assert_not Current.org.valid?
    assert_includes Current.org.errors[:logo], "must be at least 512×512 pixels"
  end

  test "optimizes logo on save" do
    original_data = file_fixture("logo-valid.png").read
    Current.org.logo.attach(
      io: StringIO.new(original_data),
      filename: "logo.png",
      content_type: "image/png")
    Current.org.save!

    assert Current.org.logo.blob.byte_size <= original_data.bytesize
  end

  test "rejects corrupt image bytes labeled as PNG" do
    Current.org.logo.attach(
      io: StringIO.new("not a valid png"),
      filename: "broken.png",
      content_type: "image/png")

    assert_not Current.org.valid?
    assert_includes Current.org.errors[:logo], "must be a PNG or JPEG image"
  end

  test "propagates transient Hot Cell failures instead of reporting invalid format" do
    previous_root = HotCell.root
    Dir.mktmpdir("hc-down", "/tmp") do |empty_root|
      HotCell.root = empty_root
      assert_raises(CSAAdmin::ConversionTemporarilyUnavailable) do
        Current.org.logo.attach(
          io: file_fixture("logo-valid.png").open,
          filename: "logo.png",
          content_type: "image/png")
      end
    end
  ensure
    HotCell.root = previous_root
  end

  test "does not validate logo when no new blob is attached" do
    assert Current.org.valid?
  end

  test "pre-generates the 480px PDF variant after logo upload" do
    perform_enqueued_jobs only: [ ActiveStorage::CreateVariantsJob, ActiveStorage::TransformJob ] do
      Current.org.logo.attach(
        io: file_fixture("logo-valid.png").open,
        filename: "logo.png",
        content_type: "image/png")
      Current.org.save!
    end

    variant = Current.org.logo.variant(:pdf)
    assert variant.processed?
    assert Current.org.logo.variant(resize_to_limit: [ 480, 480 ]).processed?
    assert variant.image.blob.service.exist?(variant.image.blob.key)
  end

  test "pre-generates the 480px PDF variant when replacing the logo" do
    perform_enqueued_jobs only: [ ActiveStorage::CreateVariantsJob, ActiveStorage::TransformJob ] do
      Current.org.logo.attach(
        io: file_fixture("logo-valid.png").open,
        filename: "logo-1.png",
        content_type: "image/png")
      Current.org.save!
    end
    previous_blob_id = Current.org.logo.blob.id

    perform_enqueued_jobs only: [ ActiveStorage::CreateVariantsJob, ActiveStorage::TransformJob ] do
      Current.org.logo.attach(
        io: file_fixture("logo-valid.png").open,
        filename: "logo-2.png",
        content_type: "image/png")
      Current.org.save!
    end

    assert_not_equal previous_blob_id, Current.org.logo.blob.id
    variant = Current.org.logo.variant(:pdf)
    assert variant.processed?
    assert variant.image.blob.service.exist?(variant.image.blob.key)
  end

  test "pre-generates the 135px PDF variant after invoice logo upload" do
    perform_enqueued_jobs only: [ ActiveStorage::CreateVariantsJob, ActiveStorage::TransformJob ] do
      Current.org.invoice_logos.attach(
        io: file_fixture("logo.png").open,
        filename: "footer.png",
        content_type: "image/png")
    end

    invoice_logo = Current.org.invoice_logos.first
    variant = invoice_logo.variant(:pdf)
    assert variant.processed?
    assert invoice_logo.variant(resize_to_limit: [ 135, 135 ]).processed?
    assert variant.image.blob.service.exist?(variant.image.blob.key)
  end
end
