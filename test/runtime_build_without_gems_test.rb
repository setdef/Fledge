# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"
require_relative "../lib/fledge/native_build"
require_relative "../tasks/reader_gems"
require "open3"
require "rbconfig"

# A runtime is built on computers and in containers whose Ruby has no gems
# (.github/scripts/linux-runtime.sh, and CI's macOS and Windows legs), so
# what RuntimeBuilder loads and runs may need nothing but Ruby's standard
# library. A child Ruby with gems disabled reads a compiled file the ways
# a runtime's build does: its license audit and glibc floor through
# Fledge::Binary (Binary::Elf, Binary::Pe, Binary::Objdump), and, on a
# computer whose builds have the tool, its hardening check through the
# tools that Fledge::Binary::Readers names (RuntimeBuilder::Hardening).
class RuntimeBuildWithoutGemsTest < Minitest::Test
  BUILD = <<~RUBY
    require "./tasks/runtime_builder"
    format, path, hardens = ARGV
    readers = LicenseAudit.readers
    require "elftools" if format == "elf"
    read = Fledge::Binary.read([path], readers:).fetch(path)
    RuntimeBuilder::GlibcRuntime.needing_glibc(File.dirname(path), readers:) if format == "elf"
    kind = { "elf" => :glibc, "macho" => :darwin, "pe" => :windows }.fetch(format)
    RuntimeBuilder::Hardening.new(kind:, readers:).missing(path) if hardens == "true"
    print read.format
  RUBY

  # Whether a runtime's build on this computer has the tool its hardening
  # check runs on a program of +format+: objdump for ELF anywhere but
  # Windows, a Mac's for Mach-O, and LLVM's, which the build of a Windows
  # runtime takes from its toolchain, for PE. This is asked of the computer
  # and not of the readers, so that a tool they stop naming fails the test.
  def tool_here?(format)
    return true unless ENV.fetch("FLEDGE_LLVM", "").empty?

    case format
    when :elf then !Gem.win_platform?
    when :macho then RUBY_PLATFORM.include?("darwin")
    else false
    end
  end

  def builds(format, bytes)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "program")
      File.binwrite(path, bytes)
      root = File.expand_path("..", __dir__)
      # bundle exec, which runs these tests, sets variables that would give
      # the child this bundle's gems, and RubyGems, which Bundler loads,
      # finds what this Ruby has installed unless its home is empty.
      environment = ENV.keys.grep(Fledge::NativeBuild::SCRUBBED).to_h { |name| [name, nil] }
      environment.update("GEM_HOME" => dir, "GEM_PATH" => dir)
      environment.update("XDG_CACHE_HOME" => cache_of_reader_gems(dir))
      out, err, status = Open3.capture3(environment, RbConfig.ruby, "--disable-gems", "-e", BUILD, format.to_s, path, tool_here?(format).to_s, chdir: root)

      assert_equal [true, format.to_s], [status.success?, out], err
    end
  end

  # A cache of downloads that holds the bundle's copy of each gem a build
  # reads compiled files with, so that the child fetches nothing.
  def cache_of_reader_gems(dir)
    ReaderGems.locked.each do |gem|
      kept = File.join(dir, "fledge", "downloads", gem.sha256)
      FileUtils.mkdir_p(kept)
      FileUtils.cp(Gem.loaded_specs.fetch(gem.name).cache_file, kept)
    end
    dir
  end

  def test_an_elf_file_is_read_with_no_gems
    builds(:elf, Binaries.elf(needed: %w[libc.so.6]))
  end

  # Fledge reads Mach-O with a tool, so a computer with none reads none.
  def test_a_mach_o_file_is_read_with_no_gems
    skip "no tool on this computer reads Mach-O files" unless tool_here?(:macho)

    builds(:macho, Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib]))
  end

  def test_a_pe_file_is_read_with_no_gems
    builds(:pe, Binaries.pe(needed: %w[KERNEL32.dll]))
  end
end
