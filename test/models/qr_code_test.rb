# frozen_string_literal: true

require "test_helper"
require "chunky_png"

class QRCodeTest < ActiveSupport::TestCase
  test "generates a 1024x1024 PNG without a logo or border padding" do
    png = plain_qr_png

    assert_equal 1024, png.width
    assert_equal 1024, png.height
    assert_equal ChunkyPNG::Color::BLACK, png[0, 0]
    assert_equal ChunkyPNG::Color::BLACK, png[1023, 0]
    assert_equal ChunkyPNG::Color::BLACK, png[0, 1023]
  end

  test "composites the swiss_cross logo onto the center of the QR code" do
    skip_qr_code_placeholder do
      bytes = QRCode.new("https://csa-admin.org", logo: :swiss_cross).image.read
      png = ChunkyPNG::Image.from_blob(bytes)

      assert_equal 1024, png.width
      assert_equal 1024, png.height
      assert_not_equal plain_qr_center, png.crop(430, 430, 160, 160)
    end
  end

  test "composites the radis logo onto the center of the QR code" do
    skip_qr_code_placeholder do
      bytes = QRCode.new("https://csa-admin.org", logo: :radis).image.read
      png = ChunkyPNG::Image.from_blob(bytes)

      assert_equal 1024, png.width
      assert_equal 1024, png.height
      assert_not_equal plain_qr_center, png.crop(430, 430, 160, 160)
    end
  end

  private

  def plain_qr_png
    @@plain_qr_png ||= skip_qr_code_placeholder do
      ChunkyPNG::Image.from_blob(QRCode.new("https://csa-admin.org").image.read)
    end
  end

  def plain_qr_center
    @@plain_qr_center ||= plain_qr_png.crop(430, 430, 160, 160)
  end
end
