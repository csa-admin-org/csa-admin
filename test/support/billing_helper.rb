# frozen_string_literal: true

module BillingHelper
  def force_invoice(member, **options)
    member.reload
    Billing::Invoicer.force_invoice!(member, **options)
  end

  def force_sent_invoice(member, **options)
    force_invoice(member, **options).tap do |invoice|
      invoice.process!
      invoice.mark_as_sent!
    end
  end

  def swiss_qr_ref(invoice)
    Billing::SwissQRReference.new(invoice)
  end

  def skip_invoice_pdf
    Thread.current[:skip_invoice_pdf] = true
  end

  def stub_invoice_pdf
    Thread.current[:skip_invoice_pdf] = :stub
  end

  def enable_invoice_pdf
    Thread.current[:skip_invoice_pdf] = false
  end

  def skip_sepa_mandate_pdf
    Thread.current[:skip_sepa_mandate_pdf] = true
  end

  def enable_sepa_mandate_pdf
    Thread.current[:skip_sepa_mandate_pdf] = false
  end
end
