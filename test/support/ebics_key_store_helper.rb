# frozen_string_literal: true

require "openssl"

Billing::EBICS::KeyStore.key_blob_iterations = 2

module EbicsKeyStoreHelper
  CACHED_RSA_KEYS = {}
  CACHED_PUBLIC_RSA_KEYS = {}
  SYNTHETIC_ENCRYPTED_KEYS = {}

  PREWARM_RSA_KEYS = [
    [ 2048, :bank_x ],
    [ 2048, :bank_e ],
    [ 2048, :a006 ],
    [ 2048, :x002 ],
    [ 2048, :e002 ],
    [ 2048, :alt_bank_x ],
    [ 2048, :onboarding ],
    [ 2048, :bunq ],
    [ 4096, :participant ],
    [ 4096, :rotated ]
  ].freeze

  def self.prewarm!
    PREWARM_RSA_KEYS.each { |bits, slot| cached_rsa_key(bits, slot) }
    public_rsa_key(cached_rsa_key(2048, :bank_x))
    public_rsa_key(cached_rsa_key(2048, :bank_e))
  end

  def self.cached_rsa_key(bits = 2048, slot = :default)
    CACHED_RSA_KEYS[[ bits, slot ]] ||= OpenSSL::PKey::RSA.generate(bits)
  end

  def self.public_rsa_key(key)
    CACHED_PUBLIC_RSA_KEYS[key.object_id] ||= OpenSSL::PKey::RSA.new(key.public_to_pem)
  end

  def cached_rsa_key(bits = 2048, slot = :default)
    EbicsKeyStoreHelper.cached_rsa_key(bits, slot)
  end

  def synthetic_ebics_key_material(host_id: "HOSTID", keysize: 2048, bank_x: nil, bank_e: nil)
    bank_x ||= cached_rsa_key(2048, :bank_x)
    bank_e ||= cached_rsa_key(2048, :bank_e)
    if keysize > 2048
      participant = cached_rsa_key(keysize, :participant)
      a006 = x002 = e002 = participant
    else
      a006 = cached_rsa_key(keysize, :a006)
      x002 = cached_rsa_key(keysize, :x002)
      e002 = cached_rsa_key(keysize, :e002)
    end
    {
      "A006" => a006,
      "X002" => x002,
      "E002" => e002,
      "#{host_id.upcase}.X002" => EbicsKeyStoreHelper.public_rsa_key(bank_x),
      "#{host_id.upcase}.E002" => EbicsKeyStoreHelper.public_rsa_key(bank_e)
    }
  end

  def synthetic_ebics_credentials(secret: "secret", url: "https://ebics.example.test", host_id: "HOSTID", user_id: "USERID", partner_id: "PARTNERID", keysize: 2048, bank_x: nil, bank_e: nil, key_material: nil)
    encrypted_keys =
      if key_material.nil? && bank_x.nil? && bank_e.nil?
        SYNTHETIC_ENCRYPTED_KEYS[[ host_id.upcase, keysize, secret ]] ||=
          encrypted_ebics_keys(synthetic_ebics_key_material(host_id: host_id, keysize: keysize), secret)
      else
        key_material ||= synthetic_ebics_key_material(
          host_id: host_id,
          keysize: keysize,
          bank_x: bank_x,
          bank_e: bank_e)
        encrypted_ebics_keys(key_material, secret)
      end

    {
      "keys" => encrypted_keys,
      "secret" => secret,
      "url" => url,
      "host_id" => host_id,
      "participant_id" => user_id,
      "client_id" => partner_id
    }
  end

  private

  def encrypted_ebics_keys(keys, secret)
    Billing::EBICS::KeyStore.encrypt_keys(keys, secret)
  end
end

ActiveSupport::Testing::Parallelization.before_fork_hook do
  EbicsKeyStoreHelper.prewarm!
end
