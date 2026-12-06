# frozen_string_literal: true

# European Payments Council: Quick Response Code
# https://github.com/mtgrosser/girocode
require "girocode"


module Billing
  class EPCQRCode
    def self.svg(invoice)
      new(invoice).svg
    end

    def initialize(invoice)
      @invoice = invoice
      @org = Current.org
      @code = build_code
    end

    def svg
      @code.to_svg
    end

    private

    def build_code
      attrs = {
        iban: @org.iban,
        name: @org.creditor_name.to_s.squish.truncate(70),
        currency: @org.currency_code,
        reference: @invoice.reference.to_s
      }
      unless @invoice.missing_amount.zero?
        attrs[:amount] = @invoice.missing_amount
      end
      Girocode.new(**attrs)
    end
  end
end
