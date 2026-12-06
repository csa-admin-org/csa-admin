# frozen_string_literal: true

require "test_helper"

class InvoicesPDFZipperTest < ActiveSupport::TestCase
  test "zips attached invoice PDFs with their filenames and contents" do
    invoice1 = invoices(:annual_fee)
    invoice2 = invoices(:other_closed)
    attach_fake_pdf(invoice1, "%PDF-1.4\ninvoice-1")
    attach_fake_pdf(invoice2, "%PDF-1.4\ninvoice-2")

    zip_file = InvoicesPDFZipper.zip(Invoice.where(id: [ invoice1.id, invoice2.id ]))

    entries = read_zip_entries(zip_file.path)
    assert_equal(
      {
        invoice1.pdf_filename => "%PDF-1.4\ninvoice-1",
        invoice2.pdf_filename => "%PDF-1.4\ninvoice-2"
      },
      entries)
  ensure
    zip_file&.unlink
  end

  test "skips invoices without an attached PDF" do
    attached_invoice = invoices(:annual_fee)
    unattached_invoice = invoices(:bob_membership)
    attach_fake_pdf(attached_invoice, "%PDF-1.4\nattached")
    assert_not unattached_invoice.pdf_file.attached?

    zip_file = InvoicesPDFZipper.zip(Invoice.where(id: [ attached_invoice.id, unattached_invoice.id ]))

    entries = read_zip_entries(zip_file.path)
    assert_equal({ attached_invoice.pdf_filename => "%PDF-1.4\nattached" }, entries)
  ensure
    zip_file&.unlink
  end

  test "produces an empty archive when no invoices have PDFs" do
    unattached_invoice = invoices(:bob_membership)
    assert_not unattached_invoice.pdf_file.attached?

    zip_file = InvoicesPDFZipper.zip(Invoice.where(id: unattached_invoice.id))

    assert_empty read_zip_entries(zip_file.path)
  ensure
    zip_file&.unlink
  end

  private

  def attach_fake_pdf(invoice, content)
    invoice.pdf_file.attach(
      io: StringIO.new(content),
      filename: invoice.pdf_filename,
      content_type: "application/pdf")
  end

  def read_zip_entries(path)
    entries = {}
    Zip::File.open(path) do |zip|
      zip.each do |entry|
        entries[entry.name] = entry.get_input_stream.read
      end
    end
    entries
  end
end
