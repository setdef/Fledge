# frozen_string_literal: true

require_relative "../provisioning_profile"
require_relative "descriptions"
require_relative "environments"
require_relative "obstacles"
require_relative "variables"

module Fledge
  class Entitlements
    class Grant # :nodoc:
      LISTED_MACS = "The provisioning profile lists the Macs that the app may run on, so the app opens on those Macs alone."

      def initialize(app, entitlements, certificate:, profile: ProvisioningProfile::None.new, notarized: false, project_keys: {})
        @app = app
        @entitlements = entitlements
        @certificate = certificate
        @profile = profile
        @notarized = notarized
        @environments = Environments.new(entitlements, profile)
        @descriptions = Descriptions.new(app, entitlements, project_keys)
      end

      def check
        problems = Obstacles.new(@app, @entitlements, certificate: @certificate, profile: @profile, notarized: @notarized).problems(self)
        raise Error, problems.join("\n") unless problems.empty?

        self
      end

      def code
        Entitlements.fledges.except(*@entitlements.refused)
      end

      def program
        code.merge(identifiers, filled, @environments.taken)
      end

      def programs
        @app.identity.windowed? ? [] : @app.programs.map(&:name)
      end

      def profile
        @profile.bytes
      end

      def identifiers
        @profile.identifiers(@app.identity.identifier).except(*@entitlements.refused)
      end

      def notes
        left_out = "Left #{DEBUGGED} out of the app, since Apple notarizes no app that has it." if undebugged?
        [left_out, *@environments.notes, (LISTED_MACS if @profile.lists_macs?), *@descriptions.missing].compact
      end

      private def filled
        @filled ||= Variables.new(@app, @entitlements, team: -> { @profile.team || @certificate.team }, prefix: -> { @profile.prefix || @certificate.team })
          .fill(undebugged? ? @entitlements.asked.except(DEBUGGED) : @entitlements.asked)
      end

      private def undebugged?
        @notarized && @entitlements.asked.key?(DEBUGGED)
      end
    end
  end
end
