# frozen_string_literal: true

require "application_system_test_case"

class Members::BillingTest < ApplicationSystemTestCase
  test "list open invoices" do
    sign_in(members(:martha))
    invoice = invoices(:annual_fee)

    visit "/billing"

    assert_text "Billing ⤷ 1 open invoice"

    assert_text "To pay CHF 30.00"
    assert_text "Annual fee CHF 30.00"
    assert_text "Payment interval Annual"

    assert_text "Open invoices"
    assert_text "01.04.24 Invoice ##{invoice.id} (Annual fee) CHF 30.00"

    assert_text "History"
    assert_text "No invoice or payment at the moment."
  end

  test "list invoices and payments history" do
    travel_to "2024-05-01"
    member = members(:john)
    memberships(:john).update!(billing_year_division: 4)
    sign_in(member)
    invoice = invoices(:other_closed)
    create_payment(amount: 42)
    create_payment(amount: 33, ignored_at: Time.current)

    visit "/billing"

    assert_text "Billing ⤷ View history"

    assert_text "Credit CHF 42.00"
    assert_text "Annual fee CHF 30.00"
    assert_text "Payment interval Quarterly"

    assert_text "Membership 2024"
    assert_text "Baskets 10x 20.00 200.00"
    assert_text "CHF 200.00"
    assert_text "Already invoiced - 0.00"
    assert_text "Remaining to invoice CHF 200.00"

    assert_text "History"
    assert_text "01.05.24 Payment without reference CHF -42.00"
    assert_text "02.04.24 Payment of #901871612 (Other) CHF -10.00"
    assert_text "01.04.24 Invoice ##{invoice.id} (Other) CHF 10.00"

    assert_no_text "-CHF 33.00"
  end

  test "list invoices for membership SEPA" do
    stub_invoice_pdf
    travel_to "2024-05-01"
    german_org(
      sepa_creditor_identifier: "DE98ZZZ09999999999",
      invoice_document_name: "Mitgliedsbestätigung")
    member = create_member(
      language: "de",
      name: "John Doe",
      country_code: "DE")
    member.sepa_mandates.create!(
      iban: "DE89370400440532013000",
      umr: "123",
      signed_on: Date.parse("2024-01-01"),
      source: "admin")
    invoice = create_membership_invoice(member: member)

    sign_in(member)
    visit "/billing"

    assert_text "Offene Rechnungen"
    assert_text "01.05.24 Mitgliedsbestätigung ##{invoice.id} (Abo. 2024)"
  end

  test "display SEPA Direct Debit section" do
    travel_to "2024-05-01"
    german_org(sepa_creditor_identifier: "DE98ZZZ09999999999")
    member = create_member(
      language: "de",
      name: "John Doe",
      country_code: "DE")
    member.sepa_mandates.create!(
      iban: "DE89370400440532013000",
      umr: "MANDATE-123",
      signed_on: Date.parse("2024-01-15"),
      source: "admin")

    sign_in(member)
    visit "/billing"

    assert_text "SEPA-Lastschriftverfahren"
    assert_text "IBAN DE89 3704 0044 0532 0130 00"
    assert_text "Mandatsreferenz MANDATE-123 (15. Januar 2024)"
  end

  test "display SEPA mandate debtor with billing name" do
    travel_to "2024-05-01"
    german_org(sepa_creditor_identifier: "DE98ZZZ09999999999")
    member = create_member(
      language: "de",
      name: "John Doe",
      country_code: "DE")
    member.sepa_mandates.create!(
      iban: "DE89370400440532013000",
      umr: "MANDATE-456",
      signed_on: Date.parse("2024-02-20"),
      source: "admin")
    member.update!(
      billing_name: "Acme GmbH",
      billing_street: "Billing Street 1",
      billing_city: "Berlin",
      billing_zip: "10115")

    sign_in(member)
    visit "/sepa_mandate/new"

    within(".sepa-debtor") do
      assert_text "Acme GmbH"
      assert_text "Billing Street 1"
      assert_text "10115 Berlin"
      assert_no_text "John Doe"
    end
  end

  test "formats EUR amounts with suffix in German billing while keeping prefix on breakdown totals" do
    travel_to "2024-05-01"
    german_org
    member = members(:john)
    member.update!(language: "de", country_code: "DE")
    invoice = invoices(:other_closed)
    invoice.update_columns(currency_code: "EUR")
    Payment.where(member: member).update_all(currency_code: "EUR")
    create_payment(amount: 42, member: member, currency_code: "EUR")

    sign_in(member)
    visit "/billing"

    assert_text "Guthaben 42.00 €"
    assert_text "Jahresbeitrag 30.00 €"
    assert_text "€ 200.00"
    assert_text "Bereits in Rechnung gestellt - 0.00"
    assert_text "Noch zu verrechnen € 200.00"
    assert_text "01.05.24 Einzahlung ohne Referenz -42.00 €"
    assert_text "01.04.24 Rechnung ##{invoice.id} (Andere) 10.00 €"
  end
end
