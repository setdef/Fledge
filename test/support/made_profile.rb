# frozen_string_literal: true

require "openssl"
require "stringio"

# Provisioning profiles of a Mac app's, signed by a certificate made for the
# test in place of Apple's: a property list in a CMS signature, with the
# keys that Apple's technical note TN3125 shows. macOS trusts none of them.
module MadeProfile
  TEAM = "ABCDE12345"

  # What a profile is made to hold unless a test says otherwise.
  NAME = "Cool App Secret Name"

  # The bytes of a profile of +certificates+, each as DER, that allows
  # +entitlements+ to the app that +application+ matches.
  def self.bytes(entitlements = {}, application: "#{TEAM}.com.example.CoolApp", team: TEAM, certificates: [], expires: Time.now + 86_400, macs: nil)
    list = {
      "Name" => NAME,
      "TeamIdentifier" => [team],
      "ExpirationDate" => expires,
      "DeveloperCertificates" => certificates.map { |der| StringIO.new(der) },
      "Entitlements" => { "com.apple.application-identifier" => application, "com.apple.developer.team-identifier" => team, **entitlements },
    }
    list["ProvisionedDevices"] = macs if macs
    signed(Fledge::PropertyList.dump(list))
  end

  # +text+ in a CMS signature, as DER.
  def self.signed(text)
    OpenSSL::PKCS7.sign(certificate, key, text, [], OpenSSL::PKCS7::BINARY).to_der
  end

  def self.key
    @key ||= OpenSSL::PKey::RSA.new(2048)
  end

  def self.certificate
    @certificate ||= OpenSSL::X509::Certificate.new.tap do |made|
      made.subject = made.issuer = OpenSSL::X509::Name.parse("/CN=Fledge Test Profiles")
      made.serial = 1
      made.version = 2
      made.public_key = key.public_key
      made.not_before = Time.now - 60
      made.not_after = Time.now + 86_400
      made.sign(key, "SHA256")
    end
  end
end
