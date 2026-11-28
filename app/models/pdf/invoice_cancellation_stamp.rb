# frozen_string_literal: true

module PDF
  class InvoiceCancellationStamp
    ROTATION_DEGREES = 10.0
    FILL_OPACITY = 0.25
    STAMP_X = 129
    STAMP_Y = 520
    STAMP_HEIGHT = 110.0

    SRGB_COLOR_SPACE =
      "[ /CalRGB << /WhitePoint [ 0.950456 1.0 1.089058 ] " \
      "/Gamma [ 2.2 2.2 2.2 ] " \
      "/Matrix [ 0.412391 0.212639 0.019331 0.357584 0.715169 0.119195 0.180481 0.072192 0.950532 ] >> ]"

    def self.stamp!(path)
      new(path).stamp!
    end

    def initialize(path)
      @path = path
    end

    def stamp!
      require "chunky_png"

      update = PDF::IncrementalUpdate.new(File.binread(@path))
      image_ref, image_width = add_stamp_image(update)
      ext_gstate_ref = update.add_object("<< /Type /ExtGState /ca #{FILL_OPACITY} >>")

      update.overlay_pages(ext_gstate_ref: ext_gstate_ref, xobject_ref: image_ref) do |gs_name, img_name|
        stamp_operators(image_width, gs_name, img_name)
      end

      File.binwrite(@path, update.render)
    end

    def stamp_path
      @stamp_path ||=
        Rails.root.join("app/assets/images/admin/canceled.#{I18n.locale}.png").to_s
    end

    private

    def add_stamp_image(update)
      datastream = ChunkyPNG::Datastream.from_file(stamp_path)
      image = ChunkyPNG::Image.from_datastream(datastream)
      srgb = datastream.other_chunks.any? { |chunk| chunk.type == "sRGB" }

      base = {
        "/Type" => "/XObject", "/Subtype" => "/Image",
        "/Width" => image.width.to_s, "/Height" => image.height.to_s,
        "/BitsPerComponent" => "8", "/Filter" => "/FlateDecode"
      }
      smask_ref = update.add_stream(
        base.merge("/ColorSpace" => "/DeviceGray"),
        Zlib::Deflate.deflate(image.to_alpha_channel_stream)
      )

      image_dict = base.merge("/ColorSpace" => srgb ? SRGB_COLOR_SPACE : "/DeviceRGB", "/SMask" => smask_ref)
      image_dict["/Intent"] = "/Perceptual" if srgb
      image_ref = update.add_stream(image_dict, Zlib::Deflate.deflate(image.to_rgb_stream))

      [ image_ref, STAMP_HEIGHT * image.width / image.height ]
    end

    def stamp_operators(image_width, gs_name, img_name)
      rad = ROTATION_DEGREES * Math::PI / 180.0
      cos_a = format("%.6f", Math.cos(rad))
      sin_a = format("%.6f", Math.sin(rad))
      neg_sin_a = format("%.6f", -Math.sin(rad))

      <<~PDF
        q
        #{cos_a} #{sin_a} #{neg_sin_a} #{cos_a} 0 0 cm
        /#{gs_name} gs
        #{format("%.6f", image_width)} 0 0 #{STAMP_HEIGHT.to_i} #{STAMP_X} #{STAMP_Y} cm
        /#{img_name} Do
        Q
      PDF
    end
  end
end
