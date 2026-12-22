# frozen_string_literal: true

require_relative "command_line"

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
      OFF = /\A(false|f|no|n|0)\z/i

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
        every(key).first || @props.fetch(key).default&.deconstruct&.first&.to_s
      end

      # Whether the switch +key+ is on: any value but an empty one and those
      # OFF matches turns it on, and nothing set leaves its default.
      def on?(key)
        word = every(key).first
        return !word.match?(OFF) if word

        @props.fetch(key).default&.deconstruct&.first == true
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

      private def variables(key)
        @props.fetch(key).envs
      end
    end
  end
end
