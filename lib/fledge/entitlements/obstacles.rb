# frozen_string_literal: true

module Fledge
  class Entitlements
    class Obstacles # :nodoc:
      NOT_HANDED_OUT = "The provisioning profile lists the Macs that the app may run on, and --notarize is for an app that you hand out. " \
        "Give the build a profile for apps that are handed out, such as a Developer ID profile, or take --notarize out."

      def initialize(app, entitlements, certificate:, profile:, notarized:)
        @app = app
        @entitlements = entitlements
        @certificate = certificate
        @profile = profile
        @notarized = notarized
      end

      # What a value is filled in with, and so whether the profile allows it,
      # can be told only once nothing else is in the way.
      def problems(grant)
        found = [*unusable_profile, unnotarizable, unprovisioned, sandboxed, unloadable].compact
        found.empty? ? unallowed(grant.program, grant.identifiers) : found
      end

      private def unusable_profile
        return @profile.problems(@app.identity.identifier, @certificate) if bundled? || !@profile.given?

        [
"#{ProvisioningProfile::FLAG} is for a windowed app, whose bundle holds the profile, and a console app has no place for one. " \
  "Take it out, or make the app windowed.",
]
      end

      private def unnotarizable
        NOT_HANDED_OUT if @notarized && @profile.lists_macs?
      end

      private def unprovisioned
        shown = @entitlements.restricted.map { |name| @entitlements.shown(name) }
        return if shown.empty? || @profile.given?

        remedy = bundled? ? "Give the build one, with #{ProvisioningProfile::FLAG} FILE" : "Only a windowed app has a place for one: make the app windowed"
        "#{file} has #{shown.join(', ')}, which macOS allows only an app with a provisioning profile. #{remedy}, " \
          "or take #{(shown.size == 1) ? 'it' : 'them'} out of the file."
      end

      private def sandboxed
        return if bundled? || !@entitlements.asked.key?(SANDBOX)

        "#{file} has #{SANDBOX}, and macOS ends a console app in the App Sandbox as it starts, since a program there needs a bundle. " \
          "Take it out of the file, or make the app windowed."
      end

      private def unloadable
        return if !@entitlements.refused.include?(LIBRARIES) || @certificate.team

        "#{file} turns #{LIBRARIES} off, and the identity in --sign has no team at Apple, so macOS wouldn't let the app load its Ruby. " \
          "Sign with an identity that Apple issued, or take that key out of the file."
      end

      private def unallowed(program, identifiers)
        names = @entitlements.restricted | (@entitlements.asked.keys & identifiers.keys)
        names.reject { |name| identifiers.fetch(name, nil) == program[name] || @profile.allows?(name, program[name]) }.map do |name|
          "#{file} has #{@entitlements.shown(name)}, which the provisioning profile doesn't allow, so macOS wouldn't open the app. " \
            "Allow it for the app's identifier at Apple's developer site and download the profile again, or change it in the file."
        end
      end

      private def bundled?
        @app.identity.windowed?
      end

      private def file
        @entitlements.file
      end
    end
  end
end
