# frozen_string_literal: true

require "test_helper"
require "nokogiri"

class Billing::SEPADirectDebitTest < ActiveSupport::TestCase
  test "returns owned pain.008.001.08 direct debit XML for invoices" do
    travel_to "2025-02-01"
    german_org(
      iban: "DE87200500001234567890",
      sepa_creditor_identifier: "DE98ZZZ09999999999")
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

    invoice1 = create_annual_fee_invoice(member: member)
    invoice2 = create_invoice(
      member: member,
      date: Date.yesterday,
      items_attributes: {
        "0" => { description: "A cool cheap thing", amount: 12.34 }
      })

    member.update!(billing_name: "Anna Changed")

    xml = Billing::SEPADirectDebit.new([ invoice1, invoice2 ]).xml
    assert_includes xml, "urn:iso:std:iso:20022:tech:xsd:pain.008.001.08"
    assert_includes xml, <<-XML
      <CreDtTm>2025-02-01T00:00:00+01:00</CreDtTm>
      <NbOfTxs>2</NbOfTxs>
      <CtrlSum>42.34</CtrlSum>
      <InitgPty>
        <Nm>Gläubiger GmbH</Nm>
        <Id>
          <OrgId>
            <Othr>
              <Id>DE98ZZZ09999999999</Id>
            </Othr>
          </OrgId>
        </Id>
      </InitgPty>
    XML
    assert_includes xml, <<-XML
      <PmtMtd>DD</PmtMtd>
      <BtchBookg>false</BtchBookg>
      <NbOfTxs>2</NbOfTxs>
      <CtrlSum>42.34</CtrlSum>
      <PmtTpInf>
        <SvcLvl>
          <Cd>SEPA</Cd>
        </SvcLvl>
        <LclInstrm>
          <Cd>CORE</Cd>
        </LclInstrm>
        <SeqTp>OOFF</SeqTp>
      </PmtTpInf>
      <ReqdColltnDt>1999-01-01</ReqdColltnDt>
      <Cdtr>
        <Nm>Gläubiger GmbH</Nm>
      </Cdtr>
      <CdtrAcct>
        <Id>
          <IBAN>DE87200500001234567890</IBAN>
        </Id>
      </CdtrAcct>
    XML
    assert_includes xml, <<-XML
      <DrctDbtTxInf>
        <PmtId>
          <InstrId>#{members(:anna).id}-#{invoice1.id}</InstrId>
          <EndToEndId>#{invoice1.reference}</EndToEndId>
        </PmtId>
        <InstdAmt Ccy="EUR">30.00</InstdAmt>
        <DrctDbtTx>
          <MndtRltdInf>
            <MndtId>123456</MndtId>
            <DtOfSgntr>2023-12-24</DtOfSgntr>
          </MndtRltdInf>
        </DrctDbtTx>
        <DbtrAgt>
          <FinInstnId>
            <Othr>
              <Id>NOTPROVIDED</Id>
            </Othr>
          </FinInstnId>
        </DbtrAgt>
        <Dbtr>
          <Nm>Anna Doe</Nm>
        </Dbtr>
        <DbtrAcct>
          <Id>
            <IBAN>DE21500500009876543210</IBAN>
          </Id>
        </DbtrAcct>
      </DrctDbtTxInf>
    XML
    assert_includes xml, <<-XML
      <DrctDbtTxInf>
        <PmtId>
          <InstrId>#{members(:anna).id}-#{invoice2.id}</InstrId>
          <EndToEndId>#{invoice2.reference}</EndToEndId>
        </PmtId>
        <InstdAmt Ccy="EUR">12.34</InstdAmt>
        <DrctDbtTx>
          <MndtRltdInf>
            <MndtId>123456</MndtId>
            <DtOfSgntr>2023-12-24</DtOfSgntr>
          </MndtRltdInf>
        </DrctDbtTx>
        <DbtrAgt>
          <FinInstnId>
            <Othr>
              <Id>NOTPROVIDED</Id>
            </Othr>
          </FinInstnId>
        </DbtrAgt>
        <Dbtr>
          <Nm>Anna Doe</Nm>
        </Dbtr>
        <DbtrAcct>
          <Id>
            <IBAN>DE21500500009876543210</IBAN>
          </Id>
        </DbtrAcct>
      </DrctDbtTxInf>
    XML
  end

  test "returns structurally valid pain.008.001.08 direct debit XML" do
    travel_to "2025-02-01"
    german_org(
      iban: "DE87200500001234567890",
      sepa_creditor_identifier: "DE98ZZZ09999999999")
    member = members(:anna)
    member.update!(language: "de", country_code: "DE")
    member.sepa_mandates.create!(
      iban: "DE21500500009876543210",
      umr: "123456",
      signed_on: Date.parse("2023-12-24"),
      source: "admin")
    member.reload

    invoice = create_annual_fee_invoice(member: member)
    message_id = "CSAADMIN/stable-message-id"
    xml = Billing::SEPADirectDebit.new(
      invoice,
      schema: Billing::SEPADirectDebit::PAIN_008_001_08,
      message_id: message_id).xml

    document = Nokogiri::XML(xml)
    namespace = "urn:iso:std:iso:20022:tech:xsd:pain.008.001.08"
    ns = { pain: namespace }

    assert_equal namespace, document.root.namespace.href
    assert_equal "#{namespace} pain.008.001.08.xsd", document.root["xsi:schemaLocation"]
    assert_equal message_id, text(document, "//pain:GrpHdr/pain:MsgId", ns)
    assert_equal "2025-02-01T00:00:00+01:00", text(document, "//pain:GrpHdr/pain:CreDtTm", ns)
    assert_equal "1", text(document, "//pain:GrpHdr/pain:NbOfTxs", ns)
    assert_equal "30.00", text(document, "//pain:GrpHdr/pain:CtrlSum", ns)
    assert_equal "DD", text(document, "//pain:PmtInf/pain:PmtMtd", ns)
    assert_equal "false", text(document, "//pain:PmtInf/pain:BtchBookg", ns)
    assert_equal "SEPA", text(document, "//pain:PmtTpInf/pain:SvcLvl/pain:Cd", ns)
    assert_equal "CORE", text(document, "//pain:PmtTpInf/pain:LclInstrm/pain:Cd", ns)
    assert_equal "OOFF", text(document, "//pain:PmtTpInf/pain:SeqTp", ns)
    assert_equal "1999-01-01", text(document, "//pain:PmtInf/pain:ReqdColltnDt", ns)
    assert_equal "NOTPROVIDED", text(document, "//pain:DbtrAgt/pain:FinInstnId/pain:Othr/pain:Id", ns)
    assert_equal "30.00", text(document, "//pain:DrctDbtTxInf/pain:InstdAmt", ns)
    assert_equal "EUR", document.at_xpath("//pain:DrctDbtTxInf/pain:InstdAmt", ns)["Ccy"]
    assert_equal "123456", text(document, "//pain:MndtId", ns)
    assert_equal "2023-12-24", text(document, "//pain:DtOfSgntr", ns)
  end

  test "raises for unsupported direct debit XML schemas" do
    german_org(sepa_creditor_identifier: "DE98ZZZ09999999999")
    member = members(:anna)
    member.update!(language: "de", country_code: "DE")
    member.sepa_mandates.create!(
      iban: "DE21500500009876543210",
      umr: "123456",
      signed_on: Date.parse("2023-12-24"),
      source: "admin")
    member.reload

    invoice = create_annual_fee_invoice(member: member)

    error = assert_raises(ArgumentError) do
      Billing::SEPADirectDebit.new(invoice, schema: "pain.008.001.99").xml
    end
    assert_equal "Unsupported SEPA direct debit schema: \"pain.008.001.99\"", error.message
  end

  test "return nil when no invoices" do
    assert_nil Billing::SEPADirectDebit.new([]).xml
  end

  test "return nil with no sepa invoice" do
    invoice = create_annual_fee_invoice(member: members(:anna))
    assert_not invoice.sepa?
    assert invoice.open?
    assert_nil Billing::SEPADirectDebit.new(invoice).xml
  end

  test "return nil with closed sepa invoice" do
    german_org(
      iban: "DE87200500001234567890",
      sepa_creditor_identifier: "DE98ZZZ09999999999")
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
    create_payment(invoice: invoice, amount: 30)
    invoice.reload

    assert invoice.sepa?
    assert invoice.closed?
    assert_nil Billing::SEPADirectDebit.new(invoice).xml
  end

  test "debits only missing_amount for partially paid sepa invoices" do
    travel_to "2025-02-01"
    german_org(
      iban: "DE87200500001234567890",
      sepa_creditor_identifier: "DE98ZZZ09999999999")
    member = members(:anna)
    member.update!(language: "de", country_code: "DE")
    member.sepa_mandates.create!(
      iban: "DE21500500009876543210",
      umr: "123456",
      signed_on: Date.parse("2023-12-24"),
      source: "admin")
    member.reload

    partial_invoice = create_other_invoice(member: member, amount: 62.50)
    create_payment(invoice: partial_invoice, amount: 58.03)
    partial_invoice.reload

    unpaid_invoice = create_other_invoice(member: member, amount: 12.34)

    xml = Billing::SEPADirectDebit.new([ partial_invoice, unpaid_invoice ], message_id: "CSAADMIN/partial").xml
    document = Nokogiri::XML(xml)
    ns = { pain: "urn:iso:std:iso:20022:tech:xsd:pain.008.001.08" }

    assert_equal "2", text(document, "//pain:GrpHdr/pain:NbOfTxs", ns)
    assert_equal "16.81", text(document, "//pain:GrpHdr/pain:CtrlSum", ns)
    assert_equal "16.81", text(document, "//pain:PmtInf/pain:CtrlSum", ns)

    txs = document.xpath("//pain:DrctDbtTxInf", ns)
    assert_equal "4.47", txs[0].at_xpath("pain:InstdAmt", ns).text
    assert_equal "12.34", txs[1].at_xpath("pain:InstdAmt", ns).text
  end

  test "excludes open sepa invoices with zero or negative missing_amount or amount" do
    german_org(
      iban: "DE87200500001234567890",
      sepa_creditor_identifier: "DE98ZZZ09999999999")
    member = members(:anna)
    member.update!(language: "de", country_code: "DE")
    member.sepa_mandates.create!(
      iban: "DE21500500009876543210",
      umr: "123456",
      signed_on: Date.parse("2023-12-24"),
      source: "admin")
    member.reload

    fully_paid_open = create_other_invoice(member: member, amount: 30)
    fully_paid_open.update_columns(paid_amount: 30, state: Invoice::OPEN_STATE)

    overpaid_open = create_other_invoice(member: member, amount: 30)
    overpaid_open.update_columns(paid_amount: 40, state: Invoice::OPEN_STATE)

    zero_invoice = create_other_invoice(member: member, amount: 30)
    zero_invoice.update_columns(amount: 0, state: Invoice::OPEN_STATE)

    payback_invoice = create_other_invoice(member: member, amount: 30)
    payback_invoice.update_columns(amount: -10, paid_amount: -20, state: Invoice::OPEN_STATE)

    assert_nil Billing::SEPADirectDebit.new([ fully_paid_open, overpaid_open, zero_invoice, payback_invoice ]).xml
  end

  test "truncates and sanitizes party names over 70 characters" do
    travel_to "2025-02-01"
    german_org(
      iban: "DE87200500001234567890",
      sepa_creditor_identifier: "DE98ZZZ09999999999")
    Current.org.update_columns(
      creditor_name: "Gläubiger\nGenossenschaft  " + ("X" * 60))
    member = members(:anna)
    member.update!(language: "de", country_code: "DE")
    member.sepa_mandates.create!(
      iban: "DE21500500009876543210",
      umr: "123456",
      signed_on: Date.parse("2023-12-24"),
      source: "admin")
    member.reload

    invoice = create_annual_fee_invoice(member: member)
    invoice.update_columns(sepa_debtor_name: "Anna\tMaria\n&  " + ("Y" * 70))

    xml = Billing::SEPADirectDebit.new(invoice, message_id: "CSAADMIN/long-names").xml
    document = Nokogiri::XML(xml)
    ns = { pain: "urn:iso:std:iso:20022:tech:xsd:pain.008.001.08" }

    assert_empty document.errors

    initg_name = text(document, "//pain:InitgPty/pain:Nm", ns)
    cdtr_name = text(document, "//pain:Cdtr/pain:Nm", ns)
    dbtr_name = text(document, "//pain:Dbtr/pain:Nm", ns)

    assert_equal 70, initg_name.length
    assert_equal initg_name, cdtr_name
    assert initg_name.start_with?("Gläubiger Genossenschaft X")
    assert initg_name.end_with?("...")

    assert_equal 70, dbtr_name.length
    assert dbtr_name.start_with?("Anna Maria & Y")
    assert dbtr_name.end_with?("...")
  end

  test "batches multiple debtors and excludes non-sepa or closed invoices" do
    travel_to "2025-02-01"
    german_org(
      iban: "DE87200500001234567890",
      sepa_creditor_identifier: "DE98ZZZ09999999999")

    anna = members(:anna)
    anna.update!(language: "de", country_code: "DE")
    anna.sepa_mandates.create!(
      iban: "DE21500500009876543210",
      umr: "UMR-ANNA",
      signed_on: Date.parse("2023-12-24"),
      source: "admin")
    anna.reload
    invoice1 = create_annual_fee_invoice(member: anna)

    max = create_member(name: "Max Mustermann", language: "de", country_code: "DE")
    max.sepa_mandates.create!(
      iban: "DE89370400440532013000",
      umr: "UMR-MAX",
      signed_on: Date.parse("2024-03-15"),
      source: "admin")
    max.reload
    invoice2 = create_other_invoice(member: max, amount: 14.55)

    closed_invoice = create_other_invoice(member: max, amount: 50.00)
    create_payment(invoice: closed_invoice, amount: 50.00)
    closed_invoice.reload

    non_sepa_member = create_member(language: "de", country_code: "DE")
    non_sepa_invoice = create_other_invoice(member: non_sepa_member, amount: 99.00)

    xml = Billing::SEPADirectDebit.new(
      [ invoice1, non_sepa_invoice, closed_invoice, invoice2 ],
      message_id: "CSAADMIN/multi-debtor").xml
    document = Nokogiri::XML(xml)
    ns = { pain: "urn:iso:std:iso:20022:tech:xsd:pain.008.001.08" }

    assert_empty document.errors
    assert_equal "2", text(document, "//pain:GrpHdr/pain:NbOfTxs", ns)
    assert_equal "44.55", text(document, "//pain:GrpHdr/pain:CtrlSum", ns)
    assert_equal "2", text(document, "//pain:PmtInf/pain:NbOfTxs", ns)
    assert_equal "44.55", text(document, "//pain:PmtInf/pain:CtrlSum", ns)

    txs = document.xpath("//pain:DrctDbtTxInf", ns)
    assert_equal 2, txs.size

    assert_equal "#{anna.id}-#{invoice1.id}", txs[0].at_xpath("pain:PmtId/pain:InstrId", ns).text
    assert_equal "30.00", txs[0].at_xpath("pain:InstdAmt", ns).text
    assert_equal "UMR-ANNA", txs[0].at_xpath("pain:DrctDbtTx/pain:MndtRltdInf/pain:MndtId", ns).text
    assert_equal "Anna Doe", txs[0].at_xpath("pain:Dbtr/pain:Nm", ns).text
    assert_equal "DE21500500009876543210", txs[0].at_xpath("pain:DbtrAcct/pain:Id/pain:IBAN", ns).text

    assert_equal "#{max.id}-#{invoice2.id}", txs[1].at_xpath("pain:PmtId/pain:InstrId", ns).text
    assert_equal "14.55", txs[1].at_xpath("pain:InstdAmt", ns).text
    assert_equal "UMR-MAX", txs[1].at_xpath("pain:DrctDbtTx/pain:MndtRltdInf/pain:MndtId", ns).text
    assert_equal "Max Mustermann", txs[1].at_xpath("pain:Dbtr/pain:Nm", ns).text
    assert_equal "DE89370400440532013000", txs[1].at_xpath("pain:DbtrAcct/pain:Id/pain:IBAN", ns).text
  end

  test "generates dated filename in current locale" do
    travel_to "2025-02-01"
    sdd = Billing::SEPADirectDebit.new([])

    assert_equal "invoices-20250201-pain.xml", sdd.filename
    I18n.with_locale(:fr) do
      assert_equal "factures-20250201-pain.xml", sdd.filename
    end
  end

  private

  def text(document, xpath, namespaces)
    document.at_xpath(xpath, namespaces).text
  end
end
