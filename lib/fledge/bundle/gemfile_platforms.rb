# frozen_string_literal: true

module Fledge
  class Bundle
    # A Gemfile's <tt>platforms:</tt> names, as Bundler::CurrentRuby answers
    # them on a CRuby: +windows+ (and its old names +mswin+, +mingw+, and
    # +x64_mingw+) on Windows, +ruby+ and +mri+ everywhere else, never
    # +jruby+ or +truffleruby+, each with an optional Ruby version, such as
    # +mri_40+. Bundler answers them for the Ruby it runs on only, so they
    # are asked here for any computer's.
    module GemfilePlatforms # :nodoc:
      # Whether Bundler sets up +dependency+ on a computer that is Windows
      # or not, as +windows+ says, whose Ruby is +ruby_version+: it has no
      # <tt>platforms:</tt>, or one of them holds there.
      def self.allow?(dependency, windows:, ruby_version:)
        dependency.platforms.empty? || dependency.platforms.any? { |name| hold?(name.to_s, windows:, ruby_version:) }
      end

      private_class_method def self.hold?(name, windows:, ruby_version:)
        base, digits = name.match(/\A(.+?)(?:_(\d+))?\z/)&.captures
        holds = case base
                when "windows", "mswin", "mswin64", "mingw", "x64_mingw" then windows
                when "ruby", "mri" then !windows
                else false
        end
        holds && (digits.nil? || ruby_version.start_with?("#{digits.to_s.chars.join('.')}."))
      end
    end
  end
end
