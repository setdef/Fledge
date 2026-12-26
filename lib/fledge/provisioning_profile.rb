# frozen_string_literal: true

require "openssl"
require_relative "error"
require_relative "property_list"

module Fledge
  class ProvisioningProfile # :nodoc:
    APPLICATION = "com.apple.application-identifier"

    TEAM = "com.apple.developer.team-identifier"

    FLAG = "--provisioning-profile"

    NOT_ONE = "#{FLAG} takes a provisioning profile for a Mac app, which Apple's developer site gives as a .provisionprofile file, " \
      "and fledge can't read the file you gave as one. Download it again."

    # A build that never reads a profile's file has none of its words to say.
    def self.at(path, read: File.method(:binread))
      raise Error, "#{FLAG} takes the path of a file, and there is none at the path you gave." unless File.file?(path)

      of(read.call(path))
    rescue SystemCallError
      raise Error, "#{FLAG} takes a file that fledge can read, and it can't read the one you gave. Check its permissions."
    end

    # The signature is checked against the certificate in the file, which
    # finds a damaged one. Whether Apple made it is macOS's to say.
    def self.of(bytes)
      signed = OpenSSL::PKCS7.new(bytes)
      sound = signed.verify([], OpenSSL::X509::Store.new, nil, OpenSSL::PKCS7::NOVERIFY)
      raise Error, NOT_ONE unless sound

      new(bytes, PropertyList.read(signed.data.to_s))
    rescue OpenSSL::OpenSSLError, ArgumentError, PropertyList::Unreadable
      raise Error, NOT_ONE
    end

    attr_reader :bytes

    attr_reader :team

    def initialize(bytes, list)
      @bytes = bytes
      @allowed = dictionary(list["Entitlements"])
      @application = text(@allowed[APPLICATION])
      @team = text(@allowed[TEAM])
      @expires = time(list["ExpirationDate"])
      @certificates = Array(list["DeveloperCertificates"]).filter_map { |certificate| certificate.string.b if certificate.is_a?(StringIO) }
      @lists_macs = list.key?("ProvisionedDevices")
    end

    def given?
      true
    end

    def lists_macs?
      @lists_macs
    end

    def prefix
      @application.split(".").first.to_s
    end

    def problems(identifier, certificate, now: Time.now)
      [
        ("The provisioning profile has expired. Make one that is valid, and give the build its file." if @expires < now),
        (another_app(identifier) unless covers?(@application, "#{prefix}.#{identifier}")),
        (UNKNOWN_CERTIFICATE unless @certificates.include?(certificate.der)),
      ].compact
    end

    UNKNOWN_CERTIFICATE = "The provisioning profile doesn't list the certificate that --sign signs with, so macOS wouldn't open the app. " \
      "Sign with an identity that the profile lists, or add its certificate to the profile, and download the profile again."

    def identifiers(identifier)
      { APPLICATION => "#{prefix}.#{identifier}", TEAM => @team }
    end

    def allows?(name, value)
      @allowed.key?(name) && covers?(@allowed[name], value)
    end

    def only(name)
      values = Array(@allowed[name])
      values.first if values.size == 1
    end

    private def another_app(identifier)
      "The provisioning profile is for an app with another identifier than #{identifier}, which #{Config::FILE} gives this one. " \
        "Make a profile for #{identifier}, or correct the identifier."
    end

    private def covers?(allowed, value)
      return value.all? { |each| covers?(allowed, each) } if value.is_a?(Array)
      return allowed.any? { |each| covers?(each, value) } if allowed.is_a?(Array)
      return allowed == value unless allowed.is_a?(String) && value.is_a?(String) && allowed.end_with?("*")

      value.start_with?(allowed.delete_suffix("*"))
    end

    private def dictionary(value)
      value.is_a?(Hash) ? value : raise(Error, NOT_ONE)
    end

    private def time(value)
      value.is_a?(DateTime) ? value.to_time : raise(Error, NOT_ONE)
    end

    private def text(value)
      (value.is_a?(String) && !value.empty?) ? value : raise(Error, NOT_ONE)
    end

    class None # :nodoc:
      def bytes
        nil
      end

      def given?
        false
      end

      def lists_macs?
        false
      end

      def team
        nil
      end

      def prefix
        nil
      end

      def problems(_identifier, _certificate)
        []
      end

      def identifiers(_identifier)
        {}
      end

      def allows?(_name, _value)
        false
      end

      def only(_name)
        nil
      end
    end
  end
end
