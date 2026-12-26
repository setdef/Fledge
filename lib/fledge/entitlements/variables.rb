# frozen_string_literal: true

module Fledge
  class Entitlements
    class Variables # :nodoc:
      VARIABLE = /\$[({]([^)}]*)[)}]/

      def initialize(app, entitlements, team:, prefix:)
        @app = app
        @entitlements = entitlements
        @prefixes = { "TeamIdentifierPrefix" => team, "AppIdentifierPrefix" => prefix }
      end

      def fill(values)
        values.to_h { |name, value| [name, filled(value, name)] }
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
        return identifier(name) if word == "CFBundleIdentifier"

        source = @prefixes[word] or
          raise Error, "#{shown(name)}, which has a variable that fledge build doesn't fill in. It fills in $(TeamIdentifierPrefix), " \
            "$(AppIdentifierPrefix), and $(CFBundleIdentifier)."
        prefix = source.call or
          raise Error, "#{shown(name)}, and the identity in --sign has no team at Apple to fill $(#{word}) in with. " \
            "Sign with an identity that Apple issued."
        "#{prefix}."
      end

      private def identifier(name)
        @app.main.identity.identifier or
          raise Error, "#{shown(name)}, and the app has no identifier. Give it one in #{Config::FILE}, " \
            "such as identifier \"com.example.CoolApp\"."
      end

      private def shown(name)
        "#{@entitlements.file} has #{@entitlements.shown(name)}"
      end
    end
  end
end
