# frozen_string_literal: true

module Fledge
  class Entitlements
    class Environments # :nodoc:
      PUSH = "com.apple.developer.aps-environment"

      ICLOUD = "com.apple.developer.icloud-container-environment"

      VALUES = { PUSH => %w[development production], ICLOUD => %w[Development Production] }.freeze

      CONTAINERS = %w[com.apple.developer.icloud-container-identifiers com.apple.developer.icloud-container-development-container-identifiers].freeze

      def initialize(entitlements, profile)
        @entitlements = entitlements
        @profile = profile
      end

      def taken
        VALUES.keys.filter_map { |name| (value = provided(name)) && [name, value] }.to_h
      end

      def notes
        [*taken.map { |name, value| "The app's #{name} is #{value}, as the provisioning profile has it; #{instead(name)}." }, *unsettled]
      end

      # The profile's value for +name+, where the app is to have it in place
      # of the file's.
      private def provided(name)
        value = @profile.only(name)
        return unless value.is_a?(String) && VALUES.fetch(name).include?(value)

        value if @entitlements.asked.key?(name) ? !@profile.allows?(name, @entitlements.values[name]) : name == ICLOUD && unsaid?
      end

      private def unsaid?
        !@entitlements.values.key?(ICLOUD) && CONTAINERS.any? { |name| @entitlements.asked.key?(name) }
      end

      private def instead(name)
        @entitlements.asked.key?(name) ? "#{@entitlements.file} has #{@entitlements.shown(name)}" : "#{@entitlements.file} doesn't have it"
      end

      private def unsettled
        return [] if !unsaid? || provided(ICLOUD)

        [
"Neither #{@entitlements.file} nor the provisioning profile settles which environment the app's iCloud containers are in. " \
  "Write #{ICLOUD} in #{@entitlements.file}, as #{VALUES.fetch(ICLOUD).join(' or ')}.",
]
      end
    end
  end
end
