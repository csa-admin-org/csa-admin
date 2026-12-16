# frozen_string_literal: true

require "test_helper"
require "base64"
require "nokogiri"
require "openssl"

class Billing::EBICS::Btf::KeyChangeOrderDataTest < ActiveSupport::TestCase
  H005_NAMESPACE = Billing::EBICS::Btf::DownloadRequest::H005_NAMESPACE
  XMLDSIG_NAMESPACE = Billing::EBICS::Btf::DownloadRequest::XMLDSIG_NAMESPACE
  SIGNATURE_NAMESPACE = Billing::EBICS::Btf::UploadPayload::SIGNATURE_NAMESPACE

  test "builds HCS request order data for all pending participant keys" do
    client = Billing::EBICS::KeyStore.new(synthetic_ebics_credentials(keysize: 4096))
    document = Nokogiri::XML(Billing::EBICS::Btf::KeyChangeOrderData.new(client: client).to_xml)

    assert_equal "HCSRequestOrderData", document.root.name
    assert_equal H005_NAMESPACE, document.root.namespace.href
    assert_equal "PARTNERID", text(document, "//h:PartnerID")
    assert_equal "USERID", text(document, "//h:UserID")
    assert_equal "X002", text(document, "//h:AuthenticationVersion")
    assert_equal "E002", text(document, "//h:EncryptionVersion")
    assert_equal "A006", document.at_xpath("//esig:SignatureVersion", namespaces).text
    assert_equal 3, document.xpath("//ds:X509IssuerSerial", namespaces).size
    assert_equal 3, document.xpath("//ds:X509Certificate", namespaces).size
    assert_equal 3, document.xpath("//ds:RSAKeyValue", namespaces).size

    auth_cert = certificate_at(document, "//h:AuthenticationPubKeyInfo")
    enc_cert = certificate_at(document, "//h:EncryptionPubKeyInfo")
    sig_cert = certificate_at(document, "//esig:SignaturePubKeyInfo")

    [ auth_cert, enc_cert, sig_cert ].each do |certificate|
      assert_equal 4096, certificate.public_key.n.to_i.bit_length
      assert_equal 2, certificate.version
      assert certificate.verify(certificate.public_key)
    end

    assert_equal client.x.key.public_key.to_der, auth_cert.public_key.to_der
    assert_equal client.e.key.public_key.to_der, enc_cert.public_key.to_der
    assert_equal client.a.key.public_key.to_der, sig_cert.public_key.to_der

    assert_certificate_extensions(sig_cert, key_usage: "Non Repudiation")
    assert_certificate_extensions(auth_cert, key_usage: "Digital Signature")
    assert_certificate_extensions(enc_cert, key_usage: "Key Encipherment, Data Encipherment")
  end

  test "CertificateBuilder produces deterministic certificates with critical EBICS extensions" do
    client = Billing::EBICS::KeyStore.new(synthetic_ebics_credentials(keysize: 2048))
    builder = Billing::EBICS::Btf::KeyChangeOrderData::CertificateBuilder.new
    issued_at = Time.utc(2026, 7, 5, 10, 0, 0)

    {
      "A006" => [ client.a.key, "Non Repudiation" ],
      "X002" => [ client.x.key, "Digital Signature" ],
      "E002" => [ client.e.key, "Key Encipherment, Data Encipherment" ]
    }.each do |version, (key, expected_key_usage)|
      cert = builder.certificate_for(key, version: version, client: client, now: issued_at)
      same_cert = builder.certificate_for(key, version: version.downcase, client: client, now: issued_at)

      assert_equal cert.to_der, same_cert.to_der
      assert_equal 2, cert.version
      assert_equal cert.subject.to_s, cert.issuer.to_s
      assert_equal issued_at - 1.minute, cert.not_before
      assert_equal issued_at + 10.years, cert.not_after
      assert cert.verify(key.public_key)
      assert_certificate_extensions(cert, key_usage: expected_key_usage)
    end

    assert_raises(KeyError) do
      builder.certificate_for(client.a.key, version: "Z999", client: client, now: issued_at)
    end
  end

  private

  def certificate_at(document, xpath)
    node = document.at_xpath("#{xpath}/ds:X509Data/ds:X509Certificate", namespaces)
    OpenSSL::X509::Certificate.new(Base64.strict_decode64(node.text))
  end

  def assert_certificate_extensions(certificate, key_usage:)
    extensions = certificate.extensions.index_by(&:oid)

    assert_equal %w[basicConstraints keyUsage], extensions.keys.sort
    assert_equal "CA:FALSE", extensions.fetch("basicConstraints").value
    assert extensions.fetch("basicConstraints").critical?
    assert_equal key_usage, extensions.fetch("keyUsage").value
    assert extensions.fetch("keyUsage").critical?
  end

  def text(document, xpath)
    document.at_xpath(xpath, namespaces).text
  end

  def namespaces
    {
      h: H005_NAMESPACE,
      ds: XMLDSIG_NAMESPACE,
      esig: SIGNATURE_NAMESPACE
    }
  end
end
