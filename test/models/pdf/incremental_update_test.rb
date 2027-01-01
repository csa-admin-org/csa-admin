# frozen_string_literal: true

require "test_helper"
require "open3"

class PDF::IncrementalUpdateTest < ActiveSupport::TestCase
  QPDF_AVAILABLE = system("which qpdf", out: File::NULL, err: File::NULL)

  test "stamps a single-page Swiss QR invoice as a byte-identical prefix incremental update" do
    orig = annual_fee_pdf_bytes
    stamped = stamp_bytes(orig, locale: :en)

    assert_equal orig, stamped.byteslice(0, orig.bytesize)
    assert_equal 1, pdf_page_count(stamped)
    assert_equal pdf_pages(orig), pdf_pages(stamped)
    assert_stamped_pages(orig, stamped, expected_xobject: :CancelStampImg)
    assert_qpdf_clean(stamped)
  end

  test "stamps every page of a multi-page invoice and shares one stamp image XObject" do
    invoice = create_invoice(items_attributes: 48.times.to_h { |i|
      [ i, { description: "A thing", amount: 10 } ]
    })
    orig = render_invoice(invoice, locale: :en)
    stamped = stamp_bytes(orig, locale: :en)

    assert_equal orig, stamped.byteslice(0, orig.bytesize)
    assert_equal 2, pdf_page_count(stamped)
    assert_equal pdf_pages(orig), pdf_pages(stamped)
    assert_stamped_pages(orig, stamped, expected_xobject: :CancelStampImg)

    doc = Pdfrb.parse(stamped)
    refs = doc.pages.map { |page| page_xobject_ref(doc, page, :CancelStampImg) }
    assert_equal refs.first, refs.last
    assert_qpdf_clean(stamped)
  end

  test "stamps all five locales and handles both sRGB and non-sRGB stamp PNGs" do
    orig = annual_fee_pdf_bytes
    orig_doc = Pdfrb.parse(orig)
    orig_pages = pdf_pages_from_doc(orig_doc)

    %w[en fr de it nl].each do |locale|
      path = Rails.root.join("app/assets/images/admin/canceled.#{locale}.png")
      assert File.file?(path), "Missing stamp PNG for locale #{locale}"

      stamped = stamp_bytes(orig, locale: locale)
      assert_equal orig, stamped.byteslice(0, orig.bytesize)

      doc = Pdfrb.parse(stamped)
      assert_equal orig_pages, pdf_pages_from_doc(doc)
      assert_stamped_docs(orig_doc, doc, expected_xobject: :CancelStampImg)

      img = resolve_xobject(doc, doc.pages.first, :CancelStampImg)
      if locale == "it"
        assert_equal :DeviceRGB, img[:ColorSpace]
      else
        assert_equal :CalRGB, img[:ColorSpace].first
      end
      assert_qpdf_clean(stamped)
    end
  end

  test "re-stamping an already-stamped PDF follows /Prev and appends a second stamp" do
    orig = annual_fee_pdf_bytes
    once = stamp_bytes(orig, locale: :en)
    twice = stamp_bytes(once, locale: :en)

    assert_equal orig, once.byteslice(0, orig.bytesize)
    assert_equal once, twice.byteslice(0, once.bytesize)
    assert_equal pdf_pages(orig), pdf_pages(twice)
    assert_stamped_pages(once, twice, expected_xobject: :CancelStampImg1)
    assert_qpdf_clean(twice)
  end

  test "handles indirect /Resources, inherited /Resources, indirect /Contents array, and missing trailing newline" do
    # Hand-built classic-xref PDF: page 1 inherits /Resources from /Pages (indirect ref),
    # page 2 has indirect /Contents array; file omits trailing newline after %%EOF.
    pdf = build_classic_pdf_with_edge_cases(trailing_newline: false)
    stamped = stamp_bytes(pdf, locale: :en)

    assert_equal pdf, stamped.byteslice(0, pdf.bytesize)
    assert_equal 2, pdf_page_count(stamped)
    assert_stamped_pages(pdf, stamped, expected_xobject: :CancelStampImg)
    assert_qpdf_clean(stamped)
  end

  test "raises UnsupportedPDF and leaves file untouched on unsupported inputs" do
    cases = {
      "xref stream" => build_xref_stream_pdf,
      "hybrid /XRefStm" => build_classic_pdf_with_edge_cases(extra_trailer: "/XRefStm 100"),
      "encrypted" => build_classic_pdf_with_edge_cases(extra_trailer: "/Encrypt 99 0 R"),
      "garbage" => "not a pdf at all\x00\x01\x02".b
    }

    cases.each do |label, bytes|
      Tempfile.create([ "unsupported", ".pdf" ], binmode: true) do |file|
        file.write(bytes)
        file.flush

        assert_raises(PDF::IncrementalUpdate::UnsupportedPDF, "Expected UnsupportedPDF for #{label}") do
          I18n.with_locale(:en) { PDF::InvoiceCancellationStamp.stamp!(file.path) }
        end

        assert_equal bytes, File.binread(file.path), "File must remain untouched for #{label}"
      end
    end
  end

  private

  def self.annual_fee_pdf_bytes
    @annual_fee_pdf_bytes ||= nil
  end

  def self.annual_fee_pdf_bytes=(bytes)
    @annual_fee_pdf_bytes = bytes.freeze
  end

  def annual_fee_pdf_bytes
    self.class.annual_fee_pdf_bytes ||= render_invoice(invoices(:annual_fee), locale: :en)
  end

  def render_invoice(invoice, locale:)
    I18n.with_locale(locale) { PDF::Invoice.new(invoice).render }
  end

  def stamp_bytes(orig_bytes, locale:)
    Tempfile.create([ "stamp", ".pdf" ], binmode: true) do |file|
      file.write(orig_bytes)
      file.flush
      I18n.with_locale(locale) { PDF::InvoiceCancellationStamp.stamp!(file.path) }
      File.binread(file.path)
    end
  end

  def assert_stamped_pages(orig_bytes, stamped_bytes, expected_xobject:)
    assert_stamped_docs(Pdfrb.parse(orig_bytes), Pdfrb.parse(stamped_bytes), expected_xobject: expected_xobject)
  end

  def assert_stamped_docs(orig_doc, stamped_doc, expected_xobject:)
    assert_equal orig_doc.pages.count, stamped_doc.pages.count

    orig_doc.pages.zip(stamped_doc.pages).each do |orig_page, stamped_page|
      orig_streams = page_raw_streams(orig_doc, orig_page)
      stamped_streams = page_raw_streams(stamped_doc, stamped_page)
      assert_equal orig_streams.size + 2, stamped_streams.size
      assert_equal orig_streams, stamped_streams[1..-2]
      assert_includes stamped_streams.last, "/#{expected_xobject} Do"

      img = resolve_xobject(stamped_doc, stamped_page, expected_xobject)
      assert_not_nil img
      assert_equal :Image, img[:Subtype]
      assert_not_nil img[:SMask]
    end
  end

  def pdf_pages_from_doc(doc)
    doc.pages.map do |page|
      PDFTextHelper::Extractor.new(doc, page).tap { |e| e.process(page.decoded_content) }.strings
    end
  end

  def page_raw_streams(doc, page)
    contents = page.value[:Contents]
    contents = doc.resolve(contents) if contents.is_a?(Pdfrb::Model::Reference)
    entries = contents.respond_to?(:to_a) ? contents.to_a : [ contents ]
    entries.map { |entry| doc.resolve(entry).decoded_stream }
  end

  def page_xobject_ref(doc, page, name)
    resources = doc.resolve(page.resources)
    xobjects = doc.resolve(resources[:XObject])
    xobjects[name]
  end

  def resolve_xobject(doc, page, name)
    ref = page_xobject_ref(doc, page, name)
    doc.resolve(ref) if ref
  end

  def assert_qpdf_clean(pdf_bytes)
    return unless QPDF_AVAILABLE

    Tempfile.create([ "qpdf_check", ".pdf" ], binmode: true) do |file|
      file.write(pdf_bytes)
      file.flush
      out, err, status = Open3.capture3("qpdf", "--check", file.path)
      assert_equal 0, status.exitstatus, "qpdf --check failed:\n#{out}\n#{err}"
    end
  end

  def build_classic_pdf_with_edge_cases(trailing_newline: true, extra_trailer: nil)
    out = +"%PDF-1.4\n".b
    offsets = {}
    add = ->(num, body) {
      offsets[num] = out.bytesize
      out << "#{num} 0 obj\n#{body}\nendobj\n".b
    }

    add.call(1, "<< /Type /Catalog /Pages 2 0 R >>")
    add.call(2, "<< /Type /Pages /Kids [ 3 0 R 4 0 R ] /Count 2 /Resources 5 0 R >>")
    add.call(3, "<< /Type /Page /Parent 2 0 R /MediaBox [ 0 0 595 842 ] /Contents 6 0 R >>")
    add.call(4, "<< /Type /Page /Parent 2 0 R /MediaBox [ 0 0 595 842 ] /Resources 5 0 R /Contents 7 0 R >>")
    add.call(5, "<< /ExtGState << /GS0 << /Type /ExtGState /ca 1 >> >> >>")
    add.call(6, "<< /Length 0 >>\nstream\n\nendstream")
    add.call(7, "[ 8 0 R ]")
    add.call(8, "<< /Length 0 >>\nstream\n\nendstream")

    xref_pos = out.bytesize
    out << "xref\n0 9\n0000000000 65535 f \n"
    (1..8).each { |n| out << format("%010d 00000 n \n", offsets[n]) }
    trailer_extra = extra_trailer ? " #{extra_trailer}" : ""
    out << "trailer\n<< /Size 9 /Root 1 0 R#{trailer_extra} >>\nstartxref\n#{xref_pos}\n%%EOF"
    out << "\n" if trailing_newline
    out
  end

  def build_xref_stream_pdf
    out = +"%PDF-1.5\n".b
    xref_pos = out.bytesize
    out << "1 0 obj\n<< /Type /XRef /Size 2 /Root 1 0 R /W [ 1 2 1 ] /Length 0 >>\nstream\n\nendstream\nendobj\n"
    out << "startxref\n#{xref_pos}\n%%EOF\n"
    out
  end
end
