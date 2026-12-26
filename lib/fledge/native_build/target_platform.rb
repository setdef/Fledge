# frozen_string_literal: true

require_relative "shell_scripts"

module Fledge
  class NativeBuild
    # What a Ruby of a build for another platform loads once its RbConfig is
    # that platform's (NativeBuild::TargetRuby, MobileExtensions::TOOLS), so
    # that it answers which platform it compiles for as that platform's Ruby
    # does, and which computer it runs on as in Ruby's own cross build
    # (<tt>template/fake.rb.in</tt> in Ruby's source). The <tt>arch</tt> of a
    # runtime's RbConfig is its RUBY_PLATFORM.
    module TargetPlatform # :nodoc:
      SOURCE = <<~RUBY + ShellScripts::SOURCE
        require "rbconfig"
        Object.send(:remove_const, :CROSS_COMPILING) if defined?(CROSS_COMPILING)
        CROSS_COMPILING = RUBY_PLATFORM
        Object.send(:remove_const, :RUBY_PLATFORM)
        RUBY_PLATFORM = RbConfig::CONFIG["arch"].dup.freeze
        Ruby.send(:remove_const, :PLATFORM)
        Ruby::PLATFORM = RUBY_PLATFORM
      RUBY
    end
  end
end
