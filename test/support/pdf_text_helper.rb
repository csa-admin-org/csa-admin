# frozen_string_literal: true

require "pdfrb"

Pdfrb::Model::Type.eager_load!
Pdfrb::Content::Operator.eager_load!

module PDFTextHelper
  def pdf_page_count(pdf_bytes)
    Pdfrb.parse(pdf_bytes).pages.count
  end

  def pdf_pages(pdf_bytes)
    doc = Pdfrb.parse(pdf_bytes)
    doc.pages.map do |page|
      Extractor.new(doc, page).tap { |e| e.process(page.decoded_content) }.strings
    end
  end

  def pdf_strings(pdf_bytes)
    pdf_pages(pdf_bytes).flatten
  end

  def stub_pdf_delivery_render(&block)
    stub_pdf = Data.define(:filename, :content_type, :render)
    original_new = PDF::Delivery.method(:new)
    PDF::Delivery.stub(:new, ->(*args, **kwargs) {
      pdf = original_new.call(*args, **kwargs)
      stub_pdf.new(filename: pdf.filename, content_type: pdf.content_type, render: "%PDF-1.4\n%%EOF\n")
    }, &block)
  end

  class Extractor < Pdfrb::Content::Processor
    attr_reader :strings

    def initialize(document, page)
      super()
      @document = document
      @page = page
      @strings = []
      @font_decoders = {}
      @active_font = nil
    end

    def show_text(str)
      decoded = decode(str)
      @strings << decoded unless decoded.empty?
    end

    def show_text_array(arr)
      text = +""
      arr.each do |element|
        text << decode(element) if element.is_a?(String)
      end
      @strings << text unless text.empty?
    end

    def update_text_state(**overrides)
      super
      @active_font = graphics_state.text_state.font_name if overrides.key?(:font_name)
    end

    private

    def decode(bytes)
      decoder = decoder_for(@active_font)
      decoder ? decoder.call(bytes.to_s) : bytes.to_s.dup.force_encoding("UTF-8")
    end

    def decoder_for(font_name)
      return if font_name.nil?
      return @font_decoders[font_name] if @font_decoders.key?(font_name)

      @font_decoders[font_name] = build_decoder(font_name)
    end

    def build_decoder(font_name)
      font_dict = find_font(font_name)
      return unless font_dict

      if (to_unicode = font_dict[:ToUnicode])
        stream = @document.resolve(to_unicode)
        if stream.is_a?(Pdfrb::Model::Cos::Stream)
          cmap = Pdfrb::Font::CMap::Parser.parse(stream.decoded_stream)
          return ->(bytes) { decode_with_cmap(cmap, bytes) }
        end
      end

      encoding = font_dict[:Encoding]
      if encoding.is_a?(Symbol) || encoding.is_a?(String)
        ->(bytes) { Pdfrb::Font::Encoding.decode(encoding, bytes) }
      end
    end

    def find_font(name)
      resources = @document.resolve(@page.resources)
      return unless resources

      fonts = @document.resolve(resources[:Font])
      fonts = fonts.value if fonts.is_a?(Pdfrb::Model::Cos::Dictionary)
      return unless fonts.is_a?(Hash)

      entry = fonts[name] || fonts[name.to_sym] || fonts[name.to_s]
      @document.resolve(entry)
    end

    def decode_with_cmap(cmap, bytes)
      out = +""
      i = 0
      len = bytes.bytesize
      while i < len
        if i + 1 < len
          code2 = (bytes.getbyte(i) << 8) | bytes.getbyte(i + 1)
          if (decoded = cmap.decode(code2))
            out << decoded
            i += 2
            next
          end
        end
        code1 = bytes.getbyte(i)
        out << (cmap.decode(code1) || (code1 < 128 ? code1.chr : "?"))
        i += 1
      end
      out
    end
  end
end
