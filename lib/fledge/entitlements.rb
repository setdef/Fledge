# frozen_string_literal: true

require_relative "config"
require_relative "error"
require_relative "mac_signing"
require_relative "property_list/in_project"

module Fledge
  class Entitlements < Data.define(:file, :values) # :nodoc:
    LIBRARIES = "com.apple.security.cs.disable-library-validation"

    SANDBOX = "com.apple.security.app-sandbox"

    DEBUGGED = "com.apple.security.get-task-allow"

    # macOS 27.2.1 ended an ad hoc signed program with any other key as it
    # started. Apple's TN3125 lists kinds of entitlement, and no rule.
    UNRESTRICTED = /\Acom\.apple\.(?:security\..+|application-identifier)\z/

    TEAM = /(?<![A-Za-z0-9])[A-Z0-9]{10}(?![A-Za-z0-9])/

    NAME = /\A[A-Za-z0-9][A-Za-z0-9._-]*\z/

    def self.fledges
      PropertyList.read(File.binread(MacSigning::ENTITLEMENTS))
    end

    def self.of(app)
      file = app.config.macos&.entitlements or return new(file: "", values: {})
      values = PropertyList.in_project(app.root, file, node: "entitlements")
      raise Error, "#{file} has a key that can't be an entitlement's name, which has only letters, digits, periods, hyphens, and underscores." unless values.keys.all?(NAME)

      new(file:, values:)
    end

    def asked
      values.except(*refused)
    end

    def refused
      values.select { |_, value| value == false }.keys
    end

    def restricted
      asked.keys.grep_v(UNRESTRICTED)
    end

    # A developer can have written a team's identifier into a value, ten
    # capitals and digits, which no message holds.
    def shown(name)
      value = values.fetch(name)
      (value == true) ? name : "#{name} (#{value.inspect.gsub(TEAM, 'TEAM')})"
    end

    def none?
      values.empty?
    end

    def unsigned
      return if asked.empty?

      "No identity signs the app, so it has none of the entitlements in #{file}: #{asked.keys.join(', ')}. To have them, sign it on a Mac, with --sign IDENTITY."
    end
  end
end

require_relative "entitlements/grant"
