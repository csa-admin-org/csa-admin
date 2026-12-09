# frozen_string_literal: true

require "test_helper"
require "chunky_png"
require "tempfile"

class PDF::SEPAMandateTest < ActiveSupport::TestCase
  setup do
    german_org(
      name: "Demo Bauernhof",
      creditor_name: "Demo Bauernhof",
      creditor_street: "Hofstrasse 42",
      creditor_zip: "30159",
      creditor_city: "Hannover",
      sepa_creditor_identifier: "DE98ZZZ09999999999")
  end

  test "renders SEPA mandate PDF with creditor, debtor, IBAN, and legal text" do
    member = members(:anna)
    member.update!(
      name: "Anna Muster",
      language: "de",
      country_code: "DE",
      street: "Hauptstraße 1",
      zip: "10115",
      city: "Berlin")
    mandate = SEPAMandate.create!(
      member: member,
      iban: "DE21500500009876543210",
      umr: "UMR-42",
      signed_on: Date.new(2026, 8, 11),
      source: "admin")

    pdf = PDF::SEPAMandate.new(mandate)
    pdf_bytes = I18n.with_locale(:de) { pdf.render }
    pages = pdf_pages(pdf_bytes)
    text = pages.flatten.join("\n")

    assert_equal "application/pdf", pdf.content_type
    assert_equal "sepa_mandate_UMR-42_2026-08-11.pdf", pdf.filename
    assert_equal mandate, pdf.mandate
    assert_equal member, pdf.member
    assert_equal 1, pages.size
    assert_includes text, "SEPA-Lastschriftmandat"
    assert_includes text, "Demo Bauernhof"
    assert_includes text, "Hofstrasse 42"
    assert_includes text, "30159 Hannover"
    assert_includes text, "DE98ZZZ09999999999"
    assert_includes text, "Anna Muster"
    assert_includes text, "Hauptstraße 1"
    assert_includes text, "10115 Berlin"
    assert_includes text, "DE21 5005 0000 9876 5432 10"
    assert_includes text, "UMR-42"
    assert_includes text, "11. August 2026"
    assert_includes text, "Ich ermächtige Demo Bauernhof"
    assert_includes text, "Hinweis: Ich kann innerhalb von acht Wochen"
    assert_includes text, "Detaillierte Einwilligungsnachweise"
    assert_not_includes text, "127.0.0.1"
  end

  test "renders localized HTML across all locales and writes PDF to file" do
    member = members(:anna)
    member.update!(language: "de", country_code: "DE")
    mandate = SEPAMandate.create!(
      member: member,
      iban: "DE21500500009876543210",
      umr: "UMR-99",
      signed_on: Date.new(2026, 8, 11),
      source: "admin")

    pdf = PDF::SEPAMandate.new(mandate)

    {
      en: "SEPA Direct Debit Mandate",
      fr: "Mandat de prélèvement SEPA",
      de: "SEPA-Lastschriftmandat",
      it: "Mandato di addebito diretto SEPA",
      nl: "SEPA-machtiging doorlopende incasso"
    }.each do |locale, expected_title|
      html = I18n.with_locale(locale) { pdf.render_html }
      assert_includes html, %(lang="#{locale}")
      assert_includes html, expected_title
    end

    Tempfile.create([ "sepa_mandate", ".pdf" ]) do |file|
      I18n.with_locale(:de) { pdf.render_file(file.path) }
      bytes = File.binread(file.path)
      assert bytes.start_with?("%PDF-")
      assert_equal 1, pdf_page_count(bytes)
    end
  end

  test "embeds org logo when rendering inside a transaction before the PDF variant exists" do
    attach_valid_logo
    assert_empty Current.org.logo.blob.variant_records

    mandate = create_sepa_mandate
    html = nil
    pdf_bytes = nil

    assert_enqueued_with(job: ActiveStorage::TransformJob) do
      ActiveRecord::Base.transaction do
        html = with_pdf_images { I18n.with_locale(:de) { PDF::SEPAMandate.new(mandate).render_html } }
        pdf_bytes = with_pdf_images { I18n.with_locale(:de) { PDF::SEPAMandate.new(mandate).render } }
      end
    end

    logo_bytes = extract_logo_bytes(html)
    logo_image = ChunkyPNG::Image.from_blob(logo_bytes)
    assert pdf_bytes.start_with?("%PDF-")
    assert_equal 480, logo_image.width
    assert_equal 480, logo_image.height
    assert_not_equal File.binread(Rails.root.join("app/assets/images/logo.png")), logo_bytes
    assert_not_equal PDF::Base::TEST_LOGO_PNG, logo_bytes

    perform_enqueued_jobs only: ActiveStorage::TransformJob

    variant = Current.org.logo.variant(:pdf)
    assert variant.processed?
    assert_equal variant.download, logo_bytes
  end

  test "creates SEPA mandate PDF with newly attached org logo inside save transaction" do
    attach_valid_logo
    assert_empty Current.org.logo.blob.variant_records

    member = members(:anna)
    member.update!(language: "de", country_code: "DE")
    enable_sepa_mandate_pdf

    mandate = with_pdf_images do
      SEPAMandate.create!(
        member: member,
        iban: "DE21500500009876543210",
        umr: "UMR-#{SecureRandom.hex(4)}",
        signed_on: Date.new(2026, 8, 11),
        source: "admin")
    end

    assert mandate.pdf.attached?
    assert mandate.pdf_on_storage?
    assert mandate.pdf.download.start_with?("%PDF-")
  ensure
    skip_sepa_mandate_pdf
  end

  test "recovers from a stale PDF logo variant record whose file is missing" do
    attach_valid_logo
    stale_variant = Current.org.logo.variant(:pdf).processed
    stale_blob = stale_variant.image.blob
    stale_blob.service.delete(stale_blob.key)
    assert stale_variant.processed?
    assert_not stale_blob.service.exist?(stale_blob.key)

    mandate = create_sepa_mandate
    html = nil
    pdf_bytes = nil

    assert_enqueued_with(job: ActiveStorage::PurgeJob) do
      html = with_pdf_images { I18n.with_locale(:de) { PDF::SEPAMandate.new(mandate).render_html } }
      pdf_bytes = with_pdf_images { I18n.with_locale(:de) { PDF::SEPAMandate.new(mandate).render } }
    end

    logo_bytes = extract_logo_bytes(html)
    logo_image = ChunkyPNG::Image.from_blob(logo_bytes)
    assert pdf_bytes.start_with?("%PDF-")
    assert_equal 480, logo_image.width
    assert_equal 480, logo_image.height
    assert_not_equal File.binread(Rails.root.join("app/assets/images/logo.png")), logo_bytes
    assert_not_equal PDF::Base::TEST_LOGO_PNG, logo_bytes

    regenerated_variant = Current.org.logo.variant(:pdf)
    assert regenerated_variant.processed?
    assert_not_equal stale_blob.id, regenerated_variant.image.blob.id
    assert regenerated_variant.image.blob.service.exist?(regenerated_variant.image.blob.key)
    assert_equal regenerated_variant.download, logo_bytes

    perform_enqueued_jobs only: ActiveStorage::PurgeJob
    assert_not ActiveStorage::Blob.exists?(stale_blob.id)
  end

  test "recovers from a stale PDF logo variant record inside a transaction" do
    attach_valid_logo
    stale_variant = Current.org.logo.variant(:pdf).processed
    stale_blob = stale_variant.image.blob
    stale_blob.service.delete(stale_blob.key)

    mandate = create_sepa_mandate
    html = nil

    assert_enqueued_with(job: ActiveStorage::TransformJob) do
      assert_enqueued_with(job: ActiveStorage::PurgeJob) do
        ActiveRecord::Base.transaction do
          html = with_pdf_images { I18n.with_locale(:de) { PDF::SEPAMandate.new(mandate).render_html } }
        end
      end
    end

    logo_bytes = extract_logo_bytes(html)
    logo_image = ChunkyPNG::Image.from_blob(logo_bytes)
    assert_equal 480, logo_image.width
    assert_equal 480, logo_image.height

    perform_enqueued_jobs only: [ ActiveStorage::PurgeJob, ActiveStorage::TransformJob ]

    regenerated_variant = Current.org.logo.variant(:pdf)
    assert regenerated_variant.processed?
    assert_not_equal stale_blob.id, regenerated_variant.image.blob.id
    assert_equal regenerated_variant.download, logo_bytes
    assert_not ActiveStorage::Blob.exists?(stale_blob.id)
  end

  test "raises FileNotFoundError when both stale variant and original org logo files are missing" do
    attach_valid_logo
    stale_variant = Current.org.logo.variant(:pdf).processed
    stale_variant.image.blob.service.delete(stale_variant.image.blob.key)
    Current.org.logo.blob.service.delete(Current.org.logo.blob.key)

    mandate = create_sepa_mandate

    assert_raises(ActiveStorage::FileNotFoundError) do
      with_pdf_images { I18n.with_locale(:de) { PDF::SEPAMandate.new(mandate).render } }
    end
  end

  test "raises FileNotFoundError instead of substituting default logo when org logo file is missing" do
    attach_valid_logo
    Current.org.logo.blob.service.delete(Current.org.logo.blob.key)

    mandate = create_sepa_mandate

    assert_raises(ActiveStorage::FileNotFoundError) do
      ActiveRecord::Base.transaction do
        with_pdf_images { I18n.with_locale(:de) { PDF::SEPAMandate.new(mandate).render } }
      end
    end
  end

  test "propagates transient Hot Cell failure when transforming logo inside a transaction" do
    attach_valid_logo
    mandate = create_sepa_mandate
    previous_root = HotCell.root

    Dir.mktmpdir("hc-down", "/tmp") do |empty_root|
      HotCell.root = empty_root
      assert_raises(CSAAdmin::ConversionTemporarilyUnavailable) do
        ActiveRecord::Base.transaction do
          with_pdf_images { I18n.with_locale(:de) { PDF::SEPAMandate.new(mandate).render } }
        end
      end
    end
  ensure
    HotCell.root = previous_root
  end

  private

  def attach_valid_logo
    Current.org.logo.attach(
      io: file_fixture("logo-valid.png").open,
      filename: "logo.png",
      content_type: "image/png")
    Current.org.save!
  end

  def create_sepa_mandate
    member = members(:anna)
    member.update!(language: "de", country_code: "DE")
    SEPAMandate.create!(
      member: member,
      iban: "DE21500500009876543210",
      umr: "UMR-#{SecureRandom.hex(4)}",
      signed_on: Date.new(2026, 8, 11),
      source: "admin")
  end

  def with_pdf_images
    previous = Thread.current[:render_pdf_images]
    Thread.current[:render_pdf_images] = true
    yield
  ensure
    Thread.current[:render_pdf_images] = previous
  end

  def extract_logo_bytes(html)
    src = Nokogiri::HTML5.parse(html).at_css("img.sepa-logo")["src"]
    Base64.decode64(src.sub(/\Adata:[^;]+;base64,/, ""))
  end
end
