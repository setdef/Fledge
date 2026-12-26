# frozen_string_literal: true

module Fledge
  class Entitlements
    class Grant # :nodoc:
      VARIABLE = /\$[({]([^)}]*)[)}]/

      def initialize(app, entitlements, certificate:, notarized: false)
        @app = app
        @entitlements = entitlements
        @certificate = certificate
        @notarized = notarized
      end

      def check
        problems = [restricted_problem, sandbox_problem, libraries_problem].compact
        raise Error, problems.join("\n") unless problems.empty?

        program
        self
      end

      def code
        Entitlements.fledges.except(*@entitlements.refused)
      end

      def program
        @program ||= code.merge(asked.to_h { |name, value| [name, filled(value, name)] })
      end

      def notes
        [("Left #{DEBUGGED} out of the app, since Apple notarizes no app that has it." if undebugged?)].compact
      end

      def programs
        windowed? ? [] : @app.programs.map(&:name)
      end

      private def asked
        undebugged? ? @entitlements.asked.except(DEBUGGED) : @entitlements.asked
      end

      private def undebugged?
        @notarized && @entitlements.asked.key?(DEBUGGED)
      end

      private def windowed?
        @app.main.identity.windowed?
      end

      private def restricted_problem
        shown = @entitlements.restricted.map { |name| @entitlements.shown(name) }
        return if shown.empty?

        "#{file} has #{shown.join(', ')}, which macOS allows only an app with a provisioning profile, and fledge build takes none. " \
          "Take #{(shown.size == 1) ? 'it' : 'them'} out of the file."
      end

      private def sandbox_problem
        return if windowed? || !@entitlements.asked.key?(SANDBOX)

        "#{file} has #{SANDBOX}, and macOS ends a console app in the App Sandbox as it starts, since a program there needs a bundle. " \
          "Take it out of the file, or make the app windowed."
      end

      private def libraries_problem
        return if !@entitlements.refused.include?(LIBRARIES) || @certificate.team

        "#{file} turns #{LIBRARIES} off, and the identity in --sign has no team at Apple, so macOS wouldn't let the app load its Ruby. " \
          "Sign with an identity that Apple issued, or take that key out of the file."
      end

      private def filled(value, name)
        case value
        when String then value.gsub(VARIABLE) { variable(Regexp.last_match(1).to_s, name) }
        when Array then value.map { |each| filled(each, name) }
        when Hash then value.transform_values { |each| filled(each, name) }
        else value
        end
      end

      private def variable(word, name)
        case word
        when "TeamIdentifierPrefix", "AppIdentifierPrefix" then "#{team(word, name)}."
        when "CFBundleIdentifier" then identifier(name)
        else
          raise Error, "#{file} has a variable in #{@entitlements.shown(name)} that fledge build doesn't fill in. It fills in $(TeamIdentifierPrefix), " \
            "$(AppIdentifierPrefix), and $(CFBundleIdentifier)."
        end
      end

      private def team(word, name)
        @certificate.team or
          raise Error, "#{file} has $(#{word}) in #{@entitlements.shown(name)}, and the identity in --sign has no team at Apple to fill it in with. " \
            "Sign with an identity that Apple issued."
      end

      private def identifier(name)
        @app.main.identity.identifier or
          raise Error, "#{file} has $(CFBundleIdentifier) in #{@entitlements.shown(name)}, and the app has no identifier. Give it one in #{Config::FILE}, " \
            "such as identifier \"com.example.CoolApp\"."
      end

      private def file
        @entitlements.file
      end
    end
  end
end
