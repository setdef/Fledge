# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"
require_relative "support/gems"

# Precompiled gems, one for each system, as a gem's author publishes
# them beside its source build: .gem files RubyGems builds here, holding
# compiled files LLVM's linker made (test/support/binaries.rb), read as
# fledge build reads a fetched gem (Fledge::GemPackage) and checked as it
# checks every gem an app ships: whether their compiled files would load
# where the app goes (Fledge::Linkage).
class PrecompiledGemsTest < Minitest::Test
  # The Ruby DLL of the runtime these tests judge Windows builds for,
  # which a gem's extension for that Ruby names.
  RUBY_DLL = "x64-ucrt-ruby400.dll"

  def setup
    TestReaders.need(self, :elf, :macho, :pe)
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@dir) if @dir
  end

  # Each file in the .gem RubyGems builds of NAME for +platform+ holding
  # +files+, by its path in the gem.
  def contents(name, platform, files)
    Fledge::GemPackage.new(FakeGem.build(@dir, name, platform:, files:).path).contents
  end

  def problems(gem, os:, provided: [], cpu: nil)
    Fledge::Linkage.new(os:, cpu:, provided:, readers: TestReaders.all).problems("precompiled 1.0.0", gem)
  end

  # A gem's build for each system carries what its extension links that
  # the system lacks, as nokogiri's carry libxml2, and needs nothing else
  # the app's computer may not have.
  def test_each_systems_build_ships_with_the_libraries_it_carries
    builds = {
      "linux" => contents("parser", "x86_64-linux-gnu", "lib/parser/parser.so" => Binaries.elf(needed: %w[libc.so.6], versions: %w[GLIBC_2.2.5 GLIBC_2.34 GLIBC_2.17])),
      "darwin" => contents("parser", "arm64-darwin", "lib/parser/parser.bundle" => Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib])),
      "windows" => contents("parser", "x64-mingw-ucrt",
        "lib/parser/parser.so" => Binaries.pe(needed: [RUBY_DLL, "KERNEL32.dll", "api-ms-win-crt-heap-l1-1-0.dll", "libxml2-16.dll"]),
        "lib/parser/libxml2-16.dll" => Binaries.pe(needed: %w[KERNEL32.dll])),
    }

    builds.each { |os, gem| assert_empty problems(gem, os:, provided: (os == "windows") ? [RUBY_DLL] : []), os }
    binaries = builds.transform_values { |gem| Fledge::Binary.parse(gem, readers: TestReaders.all).values }
    assert_equal "2.34", binaries.fetch("linux").first.glibc_minimum
    assert_equal "14.0", binaries.fetch("darwin").first.macos_minimum
  end

  # A Windows build that holds one extension for each Ruby it supports
  # (lib/NAME/RUBY/), as sqlite3's does, is judged only for the runtime's
  # Ruby: a runtime of Ruby 3.4, which carries no libother.dll, would load
  # the one for 3.4, which could not find it.
  def test_a_windows_build_is_judged_only_for_the_runtimes_own_ruby
    gem = contents("store", "x64-mingw-ucrt",
      "lib/store/3.4/store_native.so" => Binaries.pe(needed: %w[x64-ucrt-ruby340.dll libother.dll]),
      "lib/store/4.0/store_native.so" => Binaries.pe(needed: [RUBY_DLL, "KERNEL32.dll", "api-ms-win-crt-heap-l1-1-0.dll", "libxml2-16.dll"]),
      "lib/store/libxml2-16.dll" => Binaries.pe(needed: %w[KERNEL32.dll]))

    assert_empty problems(gem, os: "windows", provided: [RUBY_DLL])
    found = problems(gem, os: "windows", provided: %w[x64-ucrt-ruby340.dll])
    assert_equal 1, found.size, found.inspect
    assert_match %r{lib/store/3\.4/store_native\.so needs libother\.dll}, found.first
  end

  # A Windows build that carries a DLL for Ruby's ffi to open, as libusb's
  # do, names no Ruby, so it fits any runtime's, and is judged on each
  # processor.
  def test_a_windows_builds_library_for_ffi_needs_only_what_windows_has
    x64 = contents("usb", "x64-mingw-ucrt", "lib/usb-1.0.dll" => Binaries.pe(needed: %w[KERNEL32.dll]))
    arm64 = contents("usb", "aarch64-mingw-ucrt", "lib/usb-1.0.dll" => Binaries.pe(cpu: "aarch64", needed: %w[KERNEL32.dll opengl32.dll glu32.dll]))

    assert_empty problems(x64, os: "windows", cpu: "x86_64")
    assert_empty problems(arm64, os: "windows-arm64", cpu: "aarch64")
  end
end
