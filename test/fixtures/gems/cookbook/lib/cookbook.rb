# frozen_string_literal: true

require "fileutils"
require "rbconfig"
require "shellwords"

# Compiles the C sources of a library a gem carries, in an extconf.rb,
# with the compiler Ruby was built with, as mini_portile2 builds SQLite
# for sqlite3.
module Cookbook
  VERSION = "1.0.0"

  # Compiles each of +sources+ into an object file in the folder +into+,
  # as code that can be linked into a shared library, and returns their
  # paths.
  def self.objects(sources, into:)
    FileUtils.mkdir_p(into)
    compiler = Shellwords.split(RbConfig::CONFIG.fetch("CC")) + Shellwords.split(RbConfig::CONFIG.fetch("CCDLFLAGS", ""))
    sources.map do |source|
      object = File.join(into, "#{File.basename(source, '.c')}.#{RbConfig::CONFIG.fetch('OBJEXT')}")
      system(*compiler, "-c", source, "-o", object, exception: true)
      object
    end
  end
end
