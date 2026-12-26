# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/shared_builds"
require "stringio"

# fledge build --target compiling test/fixtures/cpp_extension, a path gem
# with a C++ extension, for Windows and for Linux with the real llvm-mingw, on
# a computer of another platform.
#
# It needs the runtimes of this computer and of each platform, and
# llvm-mingw's archive and those of the Linuxes' system files beside them, in
# FLEDGE_RUNTIME_DIR or tmp/runtime (rake runtime[x64-mingw-ucrt] writes a
# runtime there), and skips the platforms it lacks them for.
class CrossCompileTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  FIXTURE = File.join(ROOT, "test/fixtures/cpp_extension")

  # What the extension may load on each platform beside Ruby's library: the
  # system's, on ARM64 Windows the C++ library that the runtime contains, and
  # on a Linux with musl nothing of GCC's.
  WINDOWS = /\A(?:KERNEL32\.dll|api-ms-win-.*|\w+-ucrt-ruby\d+\.dll)\z/i
  GLIBC = /\A(?:libruby\.so\..*|lib(?:c|m|dl|rt|pthread|stdc\+\+|gcc_s)\.so\.\d+|ld-linux-.*)\z/
  MUSL = /\A(?:libruby\.so\..*|libc\.so)\z/
  LOADED = {
    "x64-mingw-ucrt" => WINDOWS,
    "aarch64-mingw-ucrt" => Regexp.union(WINDOWS, "libc++.dll", "libunwind.dll"),
    "x86_64-linux" => GLIBC,
    "aarch64-linux" => GLIBC,
    "x86_64-linux-musl" => MUSL,
    "aarch64-linux-musl" => MUSL,
  }.freeze

  def setup
    @computer = Fledge::Platform.local
    @runtimes = ENV.fetch("FLEDGE_RUNTIME_DIR", File.join(ROOT, "tmp/runtime"))
    why = Fledge::LlvmMingw.problem(@computer)
    skip why if why
    @dir = File.realpath(Dir.mktmpdir)
  end

  def teardown
    FileUtils.rm_rf(@dir) if @dir
  end

  # What a build for +target+ takes from FLEDGE_RUNTIME_DIR and isn't there.
  def lacking(target)
    platform = Fledge::Platform.find(target)
    pins = [Fledge::LlvmMingw::Pin.of(@computer, Fledge::LlvmMingw::PINS)]
    pins += Fledge::LinuxSystemFiles::Pin.of(platform, Fledge::LinuxSystemFiles::PINS) if platform.os == "linux"
    [@computer, platform].map { |each| Fledge::Runtimes.kit_name(each) }.concat(pins.map { |pin| File.basename(pin.url) })
      .reject { |name| File.file?(File.join(@runtimes, name)) }
  end

  # The extension that a build for +target+ puts in the app, and what the
  # build printed.
  def built(target, out)
    project = File.join(@dir, "census")
    FileUtils.cp_r(FIXTURE, project) unless File.directory?(project)
    err = StringIO.new
    settings = { "XDG_CACHE_HOME" => File.join(@dir, "cache"), "FLEDGE_RUNTIME_DIR" => @runtimes, "FLEDGE_RUNTIME_DIR_UNCHECKED" => "1" }
    status = Fledge::CLI::Build.new(out: StringIO.new, err:, env: ENV.to_h.merge(settings))
      .call(["--target", target, "--out", File.join(@dir, out), project])
    assert_equal 0, status, err.string
    compiled = Dir.glob(File.join(@dir, out, "*-#{target}", "app", "gems", "census", "lib", "census", "census.so"))
    assert_equal 1, compiled.size, err.string
    [File.binread(compiled.first), err.string]
  end

  def test_an_extension_compiles_for_another_platform_and_twice_alike
    targets, without = (LOADED.keys - [@computer.name]).partition { |target| lacking(target).empty? }
    skip "#{@runtimes} has no #{without.flat_map { |target| lacking(target) }.uniq.join(' or ')}" if targets.empty?

    targets.each do |target|
      bytes, said = built(target, "first")

      binary = Fledge::Binary.parse("census.so" => bytes).fetch("census.so")
      assert binary.for?(Fledge::Platform.find(target).cpu), target
      assert_empty binary.needed.grep_v(LOADED.fetch(target)), target
      assert_operator Gem::Version.new(binary.glibc_minimum || "0"), :<=, Gem::Version.new("2.28"), target
      assert_match(/^Compiling census \S+ for #{target} with llvm-mingw \d+$/, said)
      refute_includes bytes, @dir.b
      assert_equal bytes, built(target, "second").first, target
    end
  end
end
