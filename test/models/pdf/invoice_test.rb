# frozen_string_literal: true

require "test_helper"

class PDF::InvoiceTest < ActiveSupport::TestCase
  def save_pdf_and_return_strings(invoice)
    pdf_strings(render_invoice_pdf(invoice))
  end

  def render_invoice_pdf(invoice)
    I18n.with_locale(invoice.member.language) do
      PDF::Invoice.new(invoice).render
    end
  end

  def invoice_image_draws(invoice)
    html = I18n.with_locale(invoice.member.language) { PDF::Invoice.new(invoice).render_html }
    doc = Nokogiri::HTML5.parse(html)
    doc.css("img.invoice-footer-logo").map do |img|
      Base64.decode64(img["src"].sub(/\Adata:[^;]+;base64,/, ""))
    end
  end

  test "membership invoice includes the reduction name and a negative amount" do
    org(features: Current.org.features | [ "price_reductions" ])
    invoice = invoices(:bob_membership)
    reduction = PriceReduction.create!(names: { "en" => "Caritas" }, percentage: 10)
    MembershipPriceReduction.create!(
      membership: invoice.entity,
      price_reduction: reduction,
      percentage: 10,
      amount: 4)

    strings = save_pdf_and_return_strings(invoice)

    assert_includes strings, "Caritas"
    assert_includes strings, "-4.00"
  end

  test "membership invoice includes the promotion name and a negative amount" do
    invoice = invoices(:bob_membership)
    code = Promotion.create!(name: "Gift card", amount: 40)
    redemption = PromotionClaim.claim!(invoice.member, code, membership: invoice.entity)
    redemption.update!(benefit_amount: 40)

    strings = save_pdf_and_return_strings(invoice)

    assert_includes strings, "Gift card"
    assert_includes strings, "-40.00"
  end

  test "an expired promotion is not a line on the invoice" do
    invoice = invoices(:bob_membership)
    code = Promotion.create!(name: "Gift card", amount: 40)
    redemption = PromotionClaim.claim!(invoice.member, code, membership: invoice.entity)
    redemption.update!(benefit_amount: 40, expires_on: Date.current - 1.day)

    strings = save_pdf_and_return_strings(invoice)

    assert_not_includes strings, "Gift card"
  end

  test "membership invoice adds the reduction logo after the organization logos" do
    org(features: Current.org.features | [ "price_reductions" ])
    Current.org.invoice_logos.attach(
      io: file_fixture("logo.png").open,
      filename: "org.png",
      content_type: "image/png")
    invoice = invoices(:bob_membership)
    reduction = PriceReduction.create!(names: { "en" => "Caritas" }, percentage: 10)
    reduction.invoice_logo.attach(
      io: file_fixture("logo-not-square.png").open,
      filename: "bio.png",
      content_type: "image/png")
    MembershipPriceReduction.create!(
      membership: invoice.entity,
      price_reduction: reduction,
      percentage: 10,
      amount: 4)

    draws = invoice_image_draws(invoice).map { |draw| Digest::MD5.base64digest(draw.to_s) }
    other_draws = invoice_image_draws(invoices(:annual_fee)).map { |draw| Digest::MD5.base64digest(draw.to_s) }
    reduction_logo = Digest::MD5.base64digest(
      reduction.invoice_logo.variant(:pdf).processed.download)

    assert_equal other_draws.size + 1, draws.size
    assert_includes draws, reduction_logo
    assert_not_includes other_draws, reduction_logo
  end

  test "footer skips corrupt invoice logo on permanent Hot Cell failure" do
    Current.org.invoice_logos.attach(
      io: StringIO.new("not a valid png"),
      filename: "corrupt.png",
      content_type: "image/png")

    assert_nothing_raised { render_invoice_pdf(invoices(:annual_fee)) }
  end

  test "footer propagates transient Hot Cell failures" do
    Current.org.invoice_logos.attach(
      io: file_fixture("logo.png").open,
      filename: "org.png",
      content_type: "image/png")

    previous_root = HotCell.root
    Dir.mktmpdir("hc-down", "/tmp") do |empty_root|
      HotCell.root = empty_root
      assert_raises(CSAAdmin::ConversionTemporarilyUnavailable) do
        render_invoice_pdf(invoices(:annual_fee))
      end
    end
  ensure
    HotCell.root = previous_root
  end

  test "footer embeds invoice logo when rendered inside a transaction before variant exists" do
    Current.org.invoice_logos.attach(
      io: file_fixture("logo.png").open,
      filename: "org.png",
      content_type: "image/png")
    invoice = invoices(:annual_fee)
    draws = nil

    ActiveRecord::Base.transaction do
      draws = invoice_image_draws(invoice)
    end

    assert_equal 1, draws.size
    perform_enqueued_jobs only: ActiveStorage::TransformJob
    assert_equal Current.org.invoice_logos.first.variant(:pdf).download, draws.first
  end

  test "simple invoice full layout" do
    invoice = invoices(:annual_fee)
    pdf_strings = save_pdf_and_return_strings(invoice)

    assert_equal [
      "Invoice No.\u00A0#{invoice.id}",
      "1 April 2024",
      "Martha", "Nowhere 46", "1234 City",
      "Member No.: #{invoice.member_id}",
      "Description", "Amount (CHF)",
      "Annual fee", "30.00",
      "Total", "30.00",
      "Payable within 30 days, with our thanks.",
      "Acme", ", Nowhere 42, 1234 City // info@acme.test",
      "Receipt",
      "Account / Payable to",
      "CH44 3199 9123 0008 8901 2",
      "Acme", "Nowhere 42", "1234 City",
      "Reference", "00 00000 06148 57506 38928 10045",
      "Payable by", "Martha", "Nowhere 46", "1234 City",
      "Currency", "CHF",
      "Amount", "30.00",
      "Acceptance point",
      "Payment part",
      "Currency", "CHF",
      "Amount", "30.00",
      "Account / Payable to", "CH44 3199 9123 0008 8901 2",
      "Acme", "Nowhere 42", "1234 City",
      "Reference", swiss_qr_ref(invoice).formatted,
      "Further information",
      "Invoice #{invoice.id}",
      "Payable by", "Martha", "Nowhere 46", "1234 City"
    ], pdf_strings
  end

  test "group invoice shows the period and hides section headers with no amount" do
    travel_to "2024-04-10"
    members(:jane).update!(shop_invoice_period: "month")
    order = create_shop_order(
      member: members(:jane),
      delivery: deliveries(:monday_1),
      items_attributes: {
        "0" => {
          product_id: shop_products(:oil).id,
          product_variant_id: shop_product_variants(:oil_500).id,
          item_price: 6,
          quantity: 1
        }
      })
    invoice = Shop::OrderGroup.invoice_orders!([ order ], send_email: false).invoice
    perform_enqueued_jobs

    strings = save_pdf_and_return_strings(invoice)

    assert_includes strings, "Orders April 2024"
    assert_includes strings, order.invoice_section_description
    assert_includes strings, order.items.first.description
    assert_includes strings, "Subtotal"
    assert_includes strings, "6.00"
    assert_not_includes strings, "0.00"
    assert_not_includes invoice.items.map(&:description), "Subtotal"
  end

  test "group invoice section is a title in the member language" do
    travel_to "2024-04-10"
    org(languages: %w[en fr])
    member = members(:jane)
    member.update!(shop_invoice_period: "month", language: "fr")
    order = create_shop_order(
      member: member,
      delivery: deliveries(:monday_1),
      amount_percentage: 10,
      items_attributes: {
        "0" => {
          product_id: shop_products(:oil).id,
          product_variant_id: shop_product_variants(:oil_500).id,
          item_price: 6,
          quantity: 1
        }
      })
    invoice = Shop::OrderGroup.invoice_orders!([ order ], send_email: false).invoice
    perform_enqueued_jobs

    strings = save_pdf_and_return_strings(invoice)

    assert_includes strings, "Commandes Avril 2024"
    assert_includes strings, "Commande n°\u00A0#{order.id}, Lun. 1 Avr 24"
    assert_contains strings, [ "+10.0%", "0.60", "Sous-total", "6.60" ]
    assert_not_includes strings, "Order"
    assert_not_includes invoice.items.map(&:description), "Sous-total"
  end

  test "group invoice keeps section subtotals off the payment slip" do
    travel_to "2024-04-10"
    members(:jane).update!(shop_invoice_period: "month")
    orders = %i[monday_1 thursday_1 monday_2 thursday_2].map { |name|
      create_shop_order(
        member: members(:jane),
        delivery: deliveries(name),
        items_attributes: {
          "0" => {
            product_id: shop_products(:oil).id,
            product_variant_id: shop_product_variants(:oil_500).id,
            item_price: 1,
            quantity: 1
          }
        })
    }
    invoice = Shop::OrderGroup.invoice_orders!(orders, send_email: false).invoice
    pdf = PDF::Invoice.new(invoice)
    pages = pdf_pages(pdf.render)

    assert_equal 8, invoice.items.size
    assert_equal 2, pages.size
    assert_equal 3, pages.first.count("Subtotal")
    assert_not_includes pages.first, "Payment part"
    assert_equal 1, pages.last.count("Subtotal")
    assert_includes pages.last, "Payment part"
  end

  test "use different billing info" do
    invoice = invoices(:annual_fee)
    invoice.member.update!(
      billing_name: "Martha Office",
      billing_street: "Nowhere 42",
      billing_city: "Office City",
      billing_zip: "4321")

    pdf_strings = save_pdf_and_return_strings(invoice)

    assert_contains pdf_strings, [
      "Invoice No.\u00A0#{invoice.id}",
      "1 April 2024",
      "Martha Office", "Nowhere 42", "4321 Office City",
      "Member No.: #{invoice.member_id}"
    ]
    assert_contains pdf_strings, [
      "Account / Payable to",
      "CH44 3199 9123 0008 8901 2",
      "Acme", "Nowhere 42", "1234 City",
      "Reference", "00 00000 06148 57506 38928 10045",
      "Payable by", "Martha Office", "Nowhere 42", "4321 Office City"
    ]
    assert_contains pdf_strings, [
      "Further information",
      "Invoice #{invoice.id}",
      "Payable by", "Martha Office", "Nowhere 42", "4321 Office City"
    ]
  end

  test "shares number (positive)" do
    org(share_price: 100)
    invoice = create_invoice(shares_number: 2)
    pdf_strings = save_pdf_and_return_strings(invoice)

    assert_contains pdf_strings, [
      "Description", "Amount (CHF)",
      "Acquisition of 2 cooperative share certificates", "200.00",
      "Total", "200.00"
    ]
    assert_not_includes pdf_strings, "Remaining credit"
  end

  test "shares number (negative)" do
    org(share_price: 100)
    create_payment(amount: 75)
    invoice = create_invoice(shares_number: -2)
    pdf_strings = save_pdf_and_return_strings(invoice)

    assert_contains pdf_strings, [
      "Description", "Amount (CHF)",
      "Refund of 2 cooperative share certificates", "-200.00",
      "Total", "-200.00",
      "Remaining credit", "275.00"
    ]
  end

  test "annual membership with annual fee and complements" do
    travel_to "2024-01-01"
    memberships(:jane).update!(
      baskets_annual_price_change: -33,
      basket_complements_annual_price_change: 5)
    invoice = create_invoice(
      entity: memberships(:jane),
      annual_fee: 30,
      memberships_amount_description: "Annual amount")
    pdf_strings = save_pdf_and_return_strings(invoice)

    assert_includes pdf_strings, "01.01.24 – 31.12.24"
    assert_contains pdf_strings, [
      "Description", "Amount (CHF)",
      "Basket: Large basket 10x 30.00", "300.00",
      "Adjustment of the price of baskets", "-33.00",
      "Bread: 10x 4.00", "40.00",
      "Adjustment of the price of supplements", "5.00",
      "Depot: Bakery 10x 4.00", "40.00",
      "Annual amount", "352.00",
      "Annual amount", "352.00",
      "Annual fee", "30.00",
      "Total", "382.00"
    ]
  end

  test "annual membership with custom depot invoice name" do
    travel_to "2024-01-01"
    memberships(:jane).update!(
      baskets_annual_price_change: -33,
      basket_complements_annual_price_change: 5)
    depots(:bakery).update!(invoice_name: "Pickup point: Bakery")
    invoice = create_invoice(
      entity: memberships(:jane),
      annual_fee: 30,
      memberships_amount_description: "Annual amount")
    pdf_strings = save_pdf_and_return_strings(invoice)

    assert_contains pdf_strings, [
      "Description", "Amount (CHF)",
      "Basket: Large basket 10x 30.00", "300.00",
      "Adjustment of the price of baskets", "-33.00",
      "Bread: 10x 4.00", "40.00",
      "Adjustment of the price of supplements", "5.00",
      "Pickup point: Bakery 10x 4.00", "40.00",
      "Annual amount", "352.00",
      "Annual amount", "352.00",
      "Annual fee", "30.00",
      "Total", "382.00"
    ]
  end

  test "annual membership with activity_participations reduction" do
    travel_to "2024-01-01"
    memberships(:john).update!(
      activity_participations_demanded_annually: 4,
      activity_participations_annual_price_change: -120)
    invoice = create_invoice(
      entity: memberships(:john),
      annual_fee: nil,
      memberships_amount_description: "Annual amount")
    pdf_strings = save_pdf_and_return_strings(invoice)

    assert_contains pdf_strings, [
      "Description", "Amount (CHF)",
      "Basket: Medium basket 10x 20.00", "200.00",
      "Reduction for 2 additional ½ days", "-120.00",
      "Annual amount", "80.00",
      "Annual amount", "80.00"
    ]
  end

  test "annual membership with basket price extra" do
    travel_to "2024-01-01"
    memberships(:john).update!(basket_price_extra: 4)
    invoice = create_invoice(
      entity: memberships(:john),
      annual_fee: nil,
      memberships_amount_description: "Annual amount")
    pdf_strings = save_pdf_and_return_strings(invoice)

    assert_contains pdf_strings, [
      "Description", "Amount (CHF)",
      "Basket: Medium basket 10x 20.00", "200.00",
      "Support: 10x 4.00", "40.00",
      "Annual amount", "240.00",
      "Annual amount", "240.00"
    ]
  end

  test "annual membership with basket price extra and dynamic pricing" do
    travel_to "2024-01-01"
    Current.org.update!(
      basket_price_extra_label: "Class {{ extra | floor }}",
      basket_price_extra_dynamic_pricing: "4.2")
    memberships(:john).update!(basket_price_extra: 4)
    invoice = create_invoice(
      entity: memberships(:john),
      annual_fee: nil,
      memberships_amount_description: "Annual amount")
    pdf_strings = save_pdf_and_return_strings(invoice)

    assert_contains pdf_strings, [
      "Description", "Amount (CHF)",
      "Basket: Medium basket 10x 20.00", "200.00",
      "Support: 10x 4.20, Class 4", "42.00",
      "Annual amount", "242.00",
      "Annual amount", "242.00"
    ]
  end

  test "annual membership with membership delivery cycle price" do
    travel_to "2024-01-01"
    memberships(:john).update!(delivery_cycle_price: 3)
    invoice = create_invoice(
      entity: memberships(:john),
      annual_fee: nil,
      memberships_amount_description: "Annual amount")
    pdf_strings = save_pdf_and_return_strings(invoice)

    assert_contains pdf_strings, [
      "Description", "Amount (CHF)",
      "Basket: Medium basket 10x 20.00", "200.00",
      "Deliveries: Mondays 10x 3.00", "30.00",
      "Annual amount", "230.00",
      "Annual amount", "230.00"
    ]
  end

  test "annual membership with membership delivery cycle price and custom invoice name" do
    travel_to "2024-01-01"
    memberships(:john).update!(delivery_cycle_price: 3)
    memberships(:john).delivery_cycle.update!(invoice_name: "Custom Name")
    invoice = create_invoice(
      entity: memberships(:john),
      annual_fee: nil,
      memberships_amount_description: "Annual amount")
    pdf_strings = save_pdf_and_return_strings(invoice)

    assert_contains pdf_strings, [
      "Description", "Amount (CHF)",
      "Basket: Medium basket 10x 20.00", "200.00",
      "Custom Name 10x 3.00", "30.00",
      "Annual amount", "230.00",
      "Annual amount", "230.00"
    ]
  end

  test "quarter membership with annual fee" do
    travel_to "2024-04-01"
    invoice = create_invoice(
      entity: memberships(:john),
      annual_fee: 30,
      membership_amount_fraction: 4,
      memberships_amount_description: "Quarterly amount #1")
    pdf_strings = save_pdf_and_return_strings(invoice)

    assert_contains pdf_strings, [
      "Description", "Amount (CHF)",
      "Basket: Medium basket 10x 20.00", "200.00",
      "Annual amount", "200.00",
      "Quarterly amount #1", "50.00",
      "Annual fee", "30.00",
      "Total", "80.00"
    ]
  end

  test "quarter membership and positive balance" do
    travel_to "2024-01-01"
    create_payment(amount: 40)
    invoice = create_invoice(
      entity: memberships(:john),
      membership_amount_fraction: 4,
      memberships_amount_description: "Quarterly amount #2")
    pdf_strings = save_pdf_and_return_strings(invoice)

    assert_contains pdf_strings, [
      "Description", "Amount (CHF)",
      "Basket: Medium basket 10x 20.00", "200.00",
      "Annual amount", "200.00",
      "Quarterly amount #2", "50.00",
      "Balance", "* -40.00",
      "To be paid", "10.00",
      "* Difference between all existing invoices and all payments made at the time of issuing this invoice.",
      "The history of your invoices can be viewed at any time on your member page."
    ]
  end

  test "quarter membership and positive balance (over the price)" do
    travel_to "2024-01-01"
    create_payment(amount: 100)
    invoice = create_invoice(
      entity: memberships(:john),
      membership_amount_fraction: 4,
      memberships_amount_description: "Quarterly amount #2")
    pdf_strings = save_pdf_and_return_strings(invoice)

    assert_contains pdf_strings, [
      "Description", "Amount (CHF)",
      "Basket: Medium basket 10x 20.00", "200.00",
      "Annual amount", "200.00",
      "Quarterly amount #2", "50.00",
      "Balance", "* -100.00",
      "To be paid", "0.00",
      "Remaining credit", "50.00",
      "* Difference between all existing invoices and all payments made at the time of issuing this invoice.",
      "The history of your invoices can be viewed at any time on your member page."
    ]
  end

  test "activity participations" do
    travel_to "2024-01-01"
    invoice = create_invoice(
      entity: activity_participations(:john_harvest),
      memberships_amount_description: "Quarterly amount #2")
    pdf_strings = save_pdf_and_return_strings(invoice)

    assert_contains pdf_strings, [
      "Description", "Amount (CHF)",
      "Missed half-day on 1 July 2024 (2 participants)", "100.00",
      "Total", "100.00"
    ]
  end

  test "activity participations with VAT" do
    travel_to "2024-01-01"
    org(
      features: Current.org.features | [ :vat ],
      vat_number: "CHE-123.456.789",
      vat_membership_rate: 2.6,
      vat_activity_rate: 8.1,
      vat_shop_rate: 2.6)
    invoice = create_invoice(
      entity: activity_participations(:john_harvest))
    pdf_strings = save_pdf_and_return_strings(invoice)

    assert_contains pdf_strings, [
      "Description", "Amount (CHF)",
      "Missed half-day on 1 July 2024 (2 participants)", "100.00",
      "Total", "* 100.00",
      "* All taxes included, CHF\u00A092.51 Without taxes, CHF\u00A07.49 VAT (8.1%)",
      "VAT No. CHE-123.456.789"
    ]
  end

  test "activity participations (participant_count and fiscal_year overwrite)" do
    travel_to "2024-01-01"
    org(fiscal_year_start_month: 4)
    invoice = create_invoice(
      entity_type: "ActivityParticipation",
      missing_activity_participations_count: 3,
      missing_activity_participations_fiscal_year: 2023)
    pdf_strings = save_pdf_and_return_strings(invoice)

    assert_contains pdf_strings, [ "Invoice No.\u00A0#{invoice.id}", "1 January 2024" ]
    assert_contains pdf_strings, [
      "Description", "Amount (CHF)",
      "3 missed half-days (2023-24)", "150.00",
      "Total", "150.00"
    ]
  end

  test "with items" do
    invoice = create_invoice(
      items_attributes: {
        "0" => { description: "A cool cheap thing", amount: 10 },
        "1" => { description: "A cool less cheap thing", amount: 32 }
      })
    pdf_strings = save_pdf_and_return_strings(invoice)

    assert_contains pdf_strings, [
      "Description", "Amount (CHF)",
      "A cool cheap thing", "10.00",
      "A cool less cheap thing", "32.00",
      "Total", "42.00"
    ]
  end

  test "with items, payment, percentage, and TVA" do
    org(
      features: Current.org.features | [ :vat ],
      vat_number: "CHE-123.456.789",
      vat_membership_rate: 2.6,
      vat_activity_rate: 8.1,
      vat_shop_rate: 2.6)
    create_payment(amount: 21)
    invoice = create_invoice(
      vat_rate: 2.5,
      amount_percentage: 4.2,
      items_attributes: {
        "0" => { description: "A cool cheap thing", amount: 10 },
        "1" => { description: "A cool less cheap thing", amount: 32 }
      })
    pdf_strings = save_pdf_and_return_strings(invoice)

    assert_contains pdf_strings, [
      "Description", "Amount (CHF)",
      "A cool cheap thing", "10.00",
      "A cool less cheap thing", "32.00",
      "Total (before percentage)", "42.00",
      "+4.2%", "1.76",
      "Total", "* 43.76",
      "Balance", "** -21.00",
      "To be paid", "22.76",
      "* All taxes included, CHF\u00A042.69 Without taxes, CHF\u00A01.07 VAT (2.5%)",
      "VAT No. CHE-123.456.789",
      "** Difference between all existing invoices and all payments made at the time of issuing this invoice.",
      "The history of your invoices can be viewed at any time on your member page."
    ]
  end

  test "over 2 pages" do
    invoice = create_invoice(items_attributes: 48.times.map { |i|
      [ i, { description: "A thing", amount: 10 } ]
    }.to_h)
    pdf_strings = save_pdf_and_return_strings(invoice)

    assert_includes pdf_strings, "1 / 2"
    assert_includes pdf_strings, "2 / 2"
  end

  test "over 3 pages" do
    invoice = create_invoice(items_attributes: 49.times.map { |i|
      [ i, { description: "A thing", amount: 10 } ]
    }.to_h)
    pdf_strings = save_pdf_and_return_strings(invoice)

    assert_includes pdf_strings, "1 / 3"
    assert_includes pdf_strings, "2 / 3"
    assert_includes pdf_strings, "3 / 3"
  end

  test "shop order" do
    travel_to "2024-01-01"
    Current.org.update!(
      shop_invoice_info: "Invoice of you shop order of %{date}.")
    order = create_shop_order(
      items_attributes: {
        "0" => {
          product_id: shop_products(:oil).id,
          product_variant_id: shop_product_variants(:oil_500).id,
          item_price: 9.9,
          quantity: 2
        },
        "1" => {
          product_id: shop_products(:flour).id,
          product_variant_id: shop_product_variants(:flour_wheat).id,
          quantity: 3
        }
      })
    invoice = order.invoice!
    pdf_strings = save_pdf_and_return_strings(invoice)

    assert_includes pdf_strings, "Invoice No.\u00A0#{invoice.id}"
    assert_contains pdf_strings, [
      "Order No.\u00A0#{order.id}",
      "Delivery: 4 April 2024"
    ]
    assert_contains pdf_strings, [
      "Description", "Amount (CHF)",
      "Oil, Olive 500ml, 2x 9.90", "19.80",
      "Flour, Wheat 1kg, 3x 3.00", "9.00",
      "Total", "28.80",
      "Invoice of you shop order of 4 April 2024.",
      "Payable within 30 days, with our thanks."
    ]
  end

  test "new member fee" do
    travel_to "2023-05-01"
    invoice = Billing::InvoicerNewMemberFee.invoice(members(:john))
    pdf_strings = save_pdf_and_return_strings(invoice)

    assert_contains pdf_strings, [
      "Description", "Amount (CHF)",
      "Empty baskets", "33.00",
      "Total", "33.00"
    ]
  end

  test "Local currency invoice" do
    org(
      features: [ "local_currency" ],
      local_currency_code: "RAD",
      local_currency_wallet: "0xYourWalletAddress")

    invoice = invoices(:annual_fee)
    invoice.update!(currency_code: "RAD")
    pdf_strings = save_pdf_and_return_strings(invoice)

    assert_equal [
      "Invoice No.\u00A0#{invoice.id}",
      "1 April 2024",
      "Martha", "Nowhere 46", "1234 City",
      "Member No.: #{invoice.member_id}",
      "Description", "Amount (RAD)",
      "Annual fee", "30.00",
      "Total", "30.00",
      "Payable within 30 days, with our thanks.",
      "Acme", ", Nowhere 42, 1234 City // info@acme.test",
      "Payment in Radis",
      "Scan to pay",
      "Wallet address",  "0xYourWalletAddress",
      "Payable to", "Acme",
      "Reference", swiss_qr_ref(invoice).formatted,
      "Amount", "RAD 30.00"
    ], pdf_strings
  end

  test "France invoice" do
    travel_to "2024-01-01"
    france_org
    invoice = invoices(:annual_fee)
    invoice.update!(currency_code: "EUR")
    invoice.member.update!(language: "fr")
    pdf_strings = save_pdf_and_return_strings(invoice)

    assert_equal [
      "Facture n°\u00A0#{invoice.id}",
      "1 avril 2024",
      "Martha",
      "Nowhere 46", "1234 City",
      "N° membre: #{invoice.member_id}",
      "Description", "Montant (€)",
      "Cotisation annuelle", "30.00",
      "Total", "30.00",
      "Paiement",
      "Montant", "EUR 30.00",
      "Payable à",
      "Jardin Réunis", "1 rue de la Paix", "75000 Paris",
      "IBAN:", "FR14 2004 1010 0505 0001 3M02 606",
      "Numéro de référence / Motif du paiement", invoice.reference.formatted,
      "Payable par",
      "Martha", "Nowhere 46", "1234 City"
    ], pdf_strings
  end

  test "Germany invoice (Girocode QR)" do
    travel_to "2024-01-01"
    german_org
    invoice = invoices(:annual_fee)
    invoice.update!(id: 12345678, currency_code: "EUR")
    invoice.member.update!(
      language: "de",
      street: "Grosse Marktgasse 28",
      zip: "30952",
      city: "Ronnenberg",
      country_code: "DE")

    pdf_strings = save_pdf_and_return_strings(invoice)

    assert_equal [
      "Rechnung Nr.\u00A0#{invoice.id}",
      "1. April 2024",
      "Martha",
      "Grosse Marktgasse 28", "30952 Ronnenberg",
      "Mitgliedsnummer: #{invoice.member_id}",
      "Beschreibung", "Betrag (€)",
      "Jahresbeitrag", "30.00",
      "Gesamt", "30.00",
      "Zahlbar innerhalb der nächsten zwei Wochen",
      "Zahlteil",
      "Zahlen mit Code",
      "IBAN", "DE87 2005 0000 1234 5678 90",
      "Zahlbar an",
      "Gläubiger GmbH",
      "Referenznummer / Verwendungszweck", invoice.reference.formatted,
      "Betrag", "EUR 30.00"
    ], pdf_strings
  end

  test "Germany annual_fee invoice (SEPA)" do
    travel_to "2024-01-01"
    german_org(
      iban: "DE87200500001234567890",
      sepa_creditor_identifier: "DE98ZZZ09999999999",
      invoice_document_name: "Mitgliedsbestätigung",
      invoice_sepa_info: "Der Rechnungsbetrag wird per SEPA-Lastschrift automatisch eingezogen. Bitte stellen Sie sicher, dass Ihr Konto ausreichend gedeckt ist.")
    member = members(:anna)
    member.update!(
      language: "de",
      street: "Grosse Marktgasse 28",
      zip: "30952",
      city: "Ronnenberg",
      country_code: "DE")
    member.sepa_mandates.create!(
      iban: "DE21500500009876543210",
      umr: "123456",
      signed_on: Date.parse("2023-12-24"),
      source: "admin")
    member.reload

    invoice = create_annual_fee_invoice(member: member)
    member.update!(billing_name: "Anna Changed")
    pdf_strings = save_pdf_and_return_strings(invoice)
    assert_equal [
      "Mitgliedsbestätigung", "Nr.\u00A0#{invoice.id}",
      "1. Januar 2024",
      "Anna Doe",
      "Grosse Marktgasse 28", "30952 Ronnenberg",
      "Mitgliedsnummer: #{member.id}",
      "Beschreibung", "Betrag (€)",
      "Jahresbeitrag", "30.00",
      "Gesamt", "30.00",
      "Der Rechnungsbetrag wird per SEPA-Lastschrift automatisch eingezogen. Bitte stellen Sie sicher, dass Ihr Konto ausreichend gedeckt", "ist.",
      "SEPA-Lastschriftverfahren",
      "Betrag", "EUR 30.00",
      "Zahlbar an",
      "Gläubiger GmbH", "Sonnenallee 1", "30159 Hannover",
      "IBAN:", "DE87 2005 0000 1234 5678 90",
      "Gläubiger-ID:", "DE98ZZZ09999999999",
      "Referenznummer / Verwendungszweck", invoice.reference.formatted,
      "Zahlbar durch",
      "Anna Doe", "Grosse Marktgasse 28", "30952 Ronnenberg",
      "IBAN:", "DE21 5005 0000 9876 5432 10",
      "SEPA Mandatsreferenz:", "123456", "(24. Dez 23)"
    ], pdf_strings
  end

  test "Germany membership invoice with summary only (SEPA)" do
    travel_to "2024-01-01"
    german_org(
      iban: "DE87200500001234567890",
      sepa_creditor_identifier: "DE98ZZZ09999999999",
      invoice_membership_summary_only: true)
    membership = memberships(:jane)
    membership.member.update!(
      language: "de",
      street: "Grosse Marktgasse 28",
      zip: "30952",
      city: "Ronnenberg",
      country_code: "DE")
    membership.member.sepa_mandates.create!(
      iban: "DE21500500009876543210",
      umr: "123456",
      signed_on: Date.parse("2023-12-24"),
      source: "admin")
    membership.member.reload

    invoice = create_invoice(
      member: membership.member,
      entity: membership,
      annual_fee: 30,
      memberships_amount_description: "Jahresbetrag")

    pdf_strings = save_pdf_and_return_strings(invoice)

    # Should NOT show detailed basket/complement breakdown
    assert_not_includes pdf_strings, "Korb:"
    assert_not_includes pdf_strings, "Brot:"
    assert_not_includes pdf_strings, "Abholstelle:"

    # Should show yearly overview line
    assert_includes pdf_strings, "Jahresübersicht"
    assert_includes pdf_strings, "380.00"
  end

  test "includes previous cancelled invoices references" do
    part = activity_participations(:john_harvest)
    i1 = create_invoice(entity: part)
    i1.update_columns(state: "canceled", canceled_at: Time.current)
    i2 = create_invoice(entity: part)
    i2.update_columns(state: "canceled", canceled_at: Time.current)
    i3 = create_invoice(entity: part)

    assert_includes save_pdf_and_return_strings(i3),
      "This corrective invoice replaces the canceled invoices no. #{i1.id} and #{i2.id}."
  end

  test "footer sanitizes invoice_footer and stacks footer logos above footer text" do
    Current.org.update!(
      invoice_footer: "<b>Acme</b><script>alert(1)</script>\n<a href=\"https://example.com\">Link</a> <i>Italic</i>")
    Current.org.invoice_logos.attach(
      io: file_fixture("logo.png").open,
      filename: "org.png",
      content_type: "image/png")

    html = I18n.with_locale(invoices(:annual_fee).member.language) do
      PDF::Invoice.new(invoices(:annual_fee)).render_html
    end
    doc = Nokogiri::HTML5.parse(html)

    footer_children = doc.at_css(".invoice-footer").element_children.map { |el| el["class"] }
    assert_equal %w[invoice-footer-logos invoice-footer-text], footer_children

    footer_text = doc.at_css(".invoice-footer-text")
    assert_nil footer_text.at_css("script")
    assert_nil footer_text.at_css("a")
    assert_equal "Acme", footer_text.at_css("b").text
    assert_equal "Italic", footer_text.at_css("i").text
    assert_not_nil footer_text.at_css("br")
  end

  test "renders historical canceled membership invoice when membership entity was deleted" do
    invoice = invoices(:bob_membership)
    invoice.update_columns(state: "canceled", canceled_at: Time.current, entity_id: -1)
    invoice.reload

    assert_nil invoice.entity
    strings = save_pdf_and_return_strings(invoice)
    assert_includes strings, "Invoice No.\u00A0#{invoice.id}"
    assert_includes strings, "Description"
  end

  test "render_file writes a valid PDF that can be stamped with InvoiceCancellationStamp" do
    invoice = invoices(:annual_fee)
    Tempfile.create([ "invoice", ".pdf" ]) do |file|
      I18n.with_locale(invoice.member.language) do
        pdf = PDF::Invoice.new(invoice)
        assert_equal invoice.pdf_filename, pdf.filename
        assert_equal "application/pdf", pdf.content_type
        pdf.render_file(file.path)
        unstamped_bytes = File.binread(file.path)
        assert_operator unstamped_bytes.bytesize, :>, 0

        PDF::InvoiceCancellationStamp.stamp!(file.path)
        stamped_bytes = File.binread(file.path)
        assert_operator stamped_bytes.bytesize, :>, unstamped_bytes.bytesize
        assert_equal unstamped_bytes, stamped_bytes.byteslice(0, unstamped_bytes.bytesize)

        assert_equal pdf_pages(unstamped_bytes), pdf_pages(stamped_bytes)
        strings = pdf_strings(stamped_bytes)
        assert_includes strings, "Invoice No.\u00A0#{invoice.id}"
        assert_includes strings, "Annual fee"
      end
    end
  end

  test "Germany invoice with VAT uses suffix euro sign in VAT footnote" do
    travel_to "2024-01-01"
    german_org(
      features: Current.org.features | [ :vat ],
      vat_number: "DE123456789",
      vat_membership_rate: 7.0,
      vat_activity_rate: 7.0,
      vat_shop_rate: 7.0)
    members(:john).update!(language: "de", country_code: "DE")
    invoice = create_invoice(
      entity: activity_participations(:john_harvest),
      currency_code: "EUR")
    pdf_strings = save_pdf_and_return_strings(invoice)

    assert_contains pdf_strings, [
      "Beschreibung", "Betrag (€)",
      "Nicht geleisteter ½ Tag vom 1. Juli 2024 (2 teilnehmer)", "100.00",
      "Gesamt", "* 100.00",
      "* inkl. MwSt., 93.46\u00A0€ exkl. MwSt., 6.54\u00A0€ MwSt. (7.0%)",
      "MwSt. Nr. DE123456789"
    ]
    assert_contains pdf_strings, [ "Betrag", "EUR 100.00" ]
  end
end
