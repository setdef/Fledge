# frozen_string_literal: true

require_relative "../oldest_system"
require_relative "../platform"

module Fledge
  class InstallScripts
    # What the scripts hold of an app that its developer publishes for
    # +platforms+, by their names, and that +commands+
    # (Fledge::Packages::Command) start. It has nothing that one platform's
    # build alone knows.
    class Facts < Data.define(:app, :platforms, :commands) # :nodoc:
      # The platform that each kind of system is asked of.
      SYSTEMS = { "macos" => "arm64-darwin", "musl" => "x86_64-linux-musl", "glibc_x86_64" => "x86_64-linux", "glibc_aarch64" => "aarch64-linux" }.freeze

      # Each fact by the word that stands for it in a script's source.
      def to_h
        {
          # As the app's packages are named.
          "name" => commands.one? ? commands.fetch(0).name : app.name,
          "archives" => app.name,
          "platforms" => platforms.join(" "),
          "programs" => commands.map { |command| "#{command.name}=#{command.program.name}" }.join(" "),
          "windows" => Platform::WINDOWS_MINIMUM.split(".").fetch(2),
          **SYSTEMS.transform_values { |name| oldest(name) },
        }
      end

      # The oldest system that the app runs on, on the platform +name+.
      private def oldest(name)
        OldestSystem.of(app.on(Platform.find(name)), opt_in: app.config.opt_in_components?)&.minimum.to_s
      end
    end
  end
end
