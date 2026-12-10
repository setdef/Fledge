# frozen_string_literal: true

require "fileutils"
require "open3"
require "rbconfig"
require "shellwords"

# test/fixtures/library_data, made ready to build on this computer:
# lexicon's library compiled for it with its C compiler into the gem's
# lib/lexicon/, as lexicon's author would compile it before publishing
# the gem. Compiled files differ from one computer and compiler to the
# next, so no checkout keeps one.
module LexiconProject
  FIXTURE = File.expand_path("../fixtures/library_data", __dir__)

  # Writes the project into +dir+ and returns its folder. +compiler+ is
  # the C compiler to run, as words.
  def self.write(dir, compiler: ENV.fetch("CC") { RbConfig::CONFIG.fetch("CC") })
    project = File.join(dir, "library_data")
    FileUtils.cp_r(FIXTURE, project)
    compile(File.join(project, "gems", "lexicon"), Shellwords.split(compiler))
    project
  end

  # Compiles src/lexicon.c into +gem+'s lib/lexicon/, named for this
  # computer's processor, as lexicon's Ruby opens it.
  def self.compile(gem, compiler)
    darwin = RUBY_PLATFORM.include?("darwin")
    windows = RUBY_PLATFORM.match?(/mingw|mswin/)
    suffix = darwin ? "dylib" : (windows ? "dll" : "so")
    library = File.join(gem, "lib", "lexicon", "liblexicon.#{RUBY_PLATFORM.split('-').first}.#{suffix}")
    flags = darwin ? ["-dynamiclib", "-mmacosx-version-min=#{Fledge::Platform::MACOS_MINIMUM}"] : ["-shared", "-fPIC"]
    output, status = Open3.capture2e(*compiler, *flags, "-o", library, File.join(gem, "src", "lexicon.c"))
    raise "#{compiler.join(' ')} failed:\n#{output}" unless status.success?
  end
end
