# frozen_string_literal: true

require_relative "command_line"
require_relative "../error"
require_relative "../mobile_extensions/ndk"
require_relative "../repeatable_tar_gz"

module Fledge
  class CLI
    # What the environment sets fledge to do, by the +config+ block of the
    # usage spec, which is the one description of those settings: the
    # variables of each, the order they are read in, its type, and its
    # default. The command line reads them, and hands each part of the
    # library the values it takes.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   settings = Fledge::CLI::Settings.new({ "FLEDGE_RUNTIME_DIR" => "tmp/runtime" })
    #   settings["runtime.dir"]           # => "tmp/runtime"
    #   settings.on?("runtime.unchecked") # => false
    #--
    # SPDX-SnippetEnd
    #++
    class Settings
      # The words that turn a switch off, in any case, as Bundler reads one
      # from the environment (Bundler::Settings#to_bool, lib/bundler/settings.rb
      # in bundler 4.0.20).
      OFF = /\A(false|f|no|n|0|)\z/i

      # The settings that +env+ gives, as the +config+ block of +spec+
      # describes them.
      def initialize(env, spec = CommandLine.spec)
        @env = env
        @props = spec.config.props
      end

      # The value of the setting +key+, a path, URL, or line of text: that of
      # the first of its variables that is set and not empty, or else its
      # default, +nil+ for one that has none.
      def [](key)
        every(key).first || @props.fetch(key).default&.then { |value| value.deconstruct.join }
      end

      # Whether the switch +key+ is on: any value, or default, but an empty
      # one and those OFF matches.
      def on?(key)
        !self[key].to_s.match?(OFF)
      end

      # The values of every variable of the setting +key+ that is set and not
      # empty, in the setting's order, for one that means each of them, as
      # the Android SDKs to search.
      def every(key)
        variables(key).filter_map { |name| @env[name] unless @env[name].to_s.empty? }
      end

      # The variable the value of the setting +key+ comes from, or +nil+.
      def variable(key)
        variables(key).find { |name| !@env[name].to_s.empty? }
      end

      # Whether a variable of the setting +key+ is set, even to nothing, for
      # one that another program reads itself.
      def set?(key)
        variables(key).any? { |name| !@env[name].nil? }
      end

      # The command that signs a Windows app when a line gives none, or
      # +nil+.
      def sign_command
        command = self["sign.command"]
        command unless command.to_s.strip.empty?
      end

      # What a build hands Fledge::Assembly of the settings of its
      # installers: whether SOURCE_DATE_EPOCH is set, which an AppImage's
      # mksquashfs reads itself, and the time that the installers Fledge
      # writes record, which is SOURCE_DATE_EPOCH's or else
      # RepeatableTarGz::TIME. Raises Fledge::Error when the variable holds
      # no time.
      def installers
        { timestamped: set?("installer.time"), time: installer_time }
      end

      private def installer_time
        value = self["installer.time"] or return RepeatableTarGz::TIME
        return value.to_i if value.match?(/\A\d+\z/)

        raise Error, "#{variable('installer.time')} is #{value.inspect}, which is not a number of seconds since 1970. Set it to one, " \
          "such as what git log -1 --format=%ct prints, or unset it."
      end

      # What a build hands Fledge::MobileExtensions of the settings of
      # Android: where to look for an NDK.
      def android
        { ndk_places: MobileExtensions::NDK::Places.new(folder: self["android.ndk"], variable: variable("android.ndk"), sdks: every("android.sdk")) }
      end

      private def variables(key)
        @props.fetch(key).envs
      end
    end
  end
end
