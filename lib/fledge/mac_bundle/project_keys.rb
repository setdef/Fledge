# frozen_string_literal: true

require_relative "../config"
require_relative "../property_list/in_project"

module Fledge
  class MacBundle
    module ProjectKeys # :nodoc:
      # The keys of MacBundle#info that fledge.kdl has a setting for, whether
      # or not the project's makes Fledge write them.
      SETTINGS = {
        "CFBundleDisplayName" => "name",
        "CFBundleName" => "name",
        "CFBundleExecutable" => "name",
        "CFBundleIdentifier" => "identifier",
        "CFBundleShortVersionString" => "version",
        "CFBundleVersion" => "build",
        "CFBundleIconFile" => "icon",
        "NSHumanReadableCopyright" => "copyright",
        "LSMinimumSystemVersion" => "macos { minimum-version }",
        "CFBundleDocumentTypes" => "file-association",
      }.freeze

      # Those that describe the bundle Fledge makes.
      FIXED = %w[CFBundleInfoDictionaryVersion CFBundlePackageType].freeze

      # Those whose value is the project's to choose, in place of Fledge's.
      REPLACEABLE = %w[CFBundleDevelopmentRegion NSHighResolutionCapable].freeze

      def self.of(app)
        file = app.config.macos&.info_plist or return {}
        return without_bundle(app) unless app.identity.windowed?

        keys = PropertyList.in_project(app.root, file, node: "info-plist")
        refused = keys.keys.filter_map { |key| refusal(file, key) }
        raise Error, refused.join("\n") unless refused.empty?

        keys
      end

      # A console program built alone from a project with a windowed one has
      # no use for the file.
      private_class_method def self.without_bundle(app)
        return {} if Config.load(app.root).programs&.any?(&:windowed?)

        raise Error, "#{Config::FILE}: macos: info-plist is for a windowed app, whose bundle has an Info.plist, and a console app has none. " \
          "Take it out, or make the app windowed."
      end

      private_class_method def self.refusal(file, key)
        setting = SETTINGS[key]
        if setting
          "#{file} has #{key}, which Fledge writes from #{Config::FILE}'s #{setting}. Take the key out of #{file}, and use that setting."
        elsif FIXED.include?(key)
          "#{file} has #{key}, which Fledge writes. Take the key out of #{file}."
        end
      end
    end
  end
end
