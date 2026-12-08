# frozen_string_literal: true

require "openssl"

# A certificate authority made for one test, with Ruby's openssl library,
# and the certificate it signs for 127.0.0.1, so that a test serves
# HTTPS (LoopbackServer's +tls+) to a client that trusts the server only
# once it holds the authority's certificate. No computer's store holds an
# authority made a moment ago, so a client that finds no certificate of
# the test's refuses the server.
class TestAuthority
  # Each certificate is valid from a minute before it is made until an
  # hour after, in seconds, so that a client whose clock is behind the
  # test's accepts it.
  VALID = (-60..3600)

  def initialize
    @key = OpenSSL::PKey::EC.generate("prime256v1")
    @certificate = issue("Fledge test authority", @key, extensions: [
      ["basicConstraints", "CA:TRUE", true],
      ["keyUsage", "keyCertSign, cRLSign", true],
      ["subjectKeyIdentifier", "hash", false],
    ])
  end

  # The authority's certificate, as PEM, for a client to trust.
  def pem = @certificate.to_pem

  # A server's context, with a certificate for 127.0.0.1 that the
  # authority signed.
  def server_context
    key = OpenSSL::PKey::EC.generate("prime256v1")
    OpenSSL::SSL::SSLContext.new.tap do |context|
      context.key = key
      context.cert = issue("127.0.0.1", key, issuer: @certificate, extensions: [
        ["basicConstraints", "CA:FALSE", true],
        ["keyUsage", "digitalSignature", true],
        ["extendedKeyUsage", "serverAuth", false],
        ["subjectAltName", "IP:127.0.0.1", false],
        ["authorityKeyIdentifier", "keyid:always", false],
      ])
    end
  end

  # A certificate for +name+'s +key+, signed by the authority, or by
  # itself when it is the authority's (+issuer+ nil).
  private def issue(name, key, extensions:, issuer: nil)
    now = Time.now
    certificate = OpenSSL::X509::Certificate.new
    certificate.version = 2
    certificate.serial = OpenSSL::BN.rand(64)
    certificate.subject = OpenSSL::X509::Name.new([["CN", name]])
    certificate.issuer = (issuer || certificate).subject
    certificate.public_key = key
    certificate.not_before = now + VALID.begin
    certificate.not_after = now + VALID.end
    factory = OpenSSL::X509::ExtensionFactory.new(issuer || certificate, certificate)
    extensions.each { |extension| certificate.add_extension(factory.create_extension(*extension)) }
    certificate.sign(@key, "SHA256")
  end
end
