# frozen_string_literal: true

require "rbconfig"
require_relative "../runtimes"
require_relative "settings"

module Fledge
  class CLI
    # The <tt>fledge bundle</tt> command.
    #
    # <tt>fledge build</tt> ships the gems that a project's
    # +Gemfile.lock+ locks, and the person who has only the fledge app has
    # no +bundle+ to write it with. The app's Ruby carries Bundler, so this
    # command becomes that Bundler: it replaces the process with the
    # +bundle+ of the Ruby that runs fledge, given the words after
    # +bundle+, and Bundler's output, signals, and exit status are the
    # person's.
    #
    # Gems that Bundler installs go into a folder of fledge's cache, and it
    # looks for installed gems nowhere else, so that no command changes the
    # app that fledge runs from.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   # Becomes bundle lock, so nothing after it runs:
    #   Fledge::CLI::BundleCommand.new.call(["lock"])
    #--
    # SPDX-SnippetEnd
    #++
    class BundleCommand
      # The variables of another Ruby, which would change what this one
      # loads, as a build keeps them from the Ruby it compiles with
      # (Fledge::NativeBuild::SCRUBBED). Bundler's settings pass.
      ANOTHER_RUBYS = /\A(RUBY|GEM_|GEMRC\z)/i

      # Creates the command.
      #
      # [env] The person's environment (default: the one fledge was
      #       started in, as <tt>Bundler.original_env</tt> has it, since
      #       fledge itself runs under the app's Bundler).
      # [kernel] What replaces the process, with +exec+ (default: Kernel).
      def initialize(env: BundleCommand.persons_env, kernel: Kernel)
        @env = env
        @kernel = kernel
      end

      # The environment fledge was started in.
      def self.persons_env
        require "bundler"
        ::Bundler.original_env
      end

      # Becomes <tt>bundle</tt> with +words+, and never returns. Given
      # arguments beside the program, +exec+ starts no shell.
      def call(words)
        @kernel.exec(env, RbConfig.ruby, File.join(RbConfig::CONFIG["bindir"], "bundle"), *words, unsetenv_others: true)
      end

      private def env
        home = gem_home
        @env.reject { |name, _| name.match?(ANOTHER_RUBYS) }.merge("GEM_HOME" => home, "GEM_PATH" => home)
      end

      # The folder for the gems of this Ruby on this platform, beside the
      # runtimes fledge keeps.
      private def gem_home
        cache = File.dirname(Runtimes.new(cache_home: Settings.new(@env)["cache.home"]).cache)
        File.join(cache, "bundle", "#{Gem.ruby_api_version}-#{Gem::Platform.local}")
      end
    end
  end
end
