# frozen_string_literal: true

require "fileutils"

# What the tests that copy a program check in place of File.executable?:
# Windows has no executable bit and knows a program by its extension, so
# File.executable? is false there for an extensionless program the build
# copied with its mode. The tests record the copies the code asks
# FileUtils for, and check that each asked to preserve the mode.
module CopiesAsked
  # Runs the block, and returns what it returned with the copies it asked
  # for, each as [source, target, options], in order.
  private def copies_asked
    asked = []
    originals = %i[cp cp_r].to_h { |name| [name, FileUtils.method(name)] }
    originals.each do |name, original|
      FileUtils.define_singleton_method(name) do |source, target, **options|
        asked << [source, target, options]
        original.call(source, target, **options)
      end
    end
    [yield, asked]
  ensure
    originals.each { |name, original| FileUtils.define_singleton_method(name, original) }
  end
end
