# frozen_string_literal: true

module Fledge
  class Entitlements
    class Descriptions # :nodoc:
      # The key of the sentence that macOS shows a person when an app asks
      # for a device, without which it ends the app (Apple's "Requesting
      # authorization to capture and save media").
      DEVICES = {
        "com.apple.security.device.audio-input" => %w[NSMicrophoneUsageDescription microphone],
        "com.apple.security.device.camera" => %w[NSCameraUsageDescription camera],
      }.freeze

      def initialize(app, entitlements, project_keys)
        @app = app
        @entitlements = entitlements
        @project_keys = project_keys
      end

      # What to tell the developer of each device the app may use and can't.
      def missing
        return [] unless @app.identity.windowed?

        DEVICES.filter_map do |name, (key, device)|
          next if !@entitlements.asked.key?(name) || @project_keys.key?(key)

          "#{@entitlements.file} has #{name}, and the app's Info.plist has no #{key}, so macOS will end the app when it uses the #{device}. " \
            "Add that key, with the sentence macOS shows the person, to the list that #{Config::FILE}'s macos { info-plist } names."
        end
      end
    end
  end
end
