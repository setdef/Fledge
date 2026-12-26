# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/shared_builds"
require "stringio"

# fledge build --target compiling test/fixtures/cpp_extension, a path gem
# with a C++ extension, for Windows on x64 and ARM64 with the real
# llvm-mingw, on a computer of another platform.
#
# It needs the runtimes of this computer and of both Windows platforms, and
# llvm-mingw's archive beside them, in FLEDGE_RUNTIME_DIR or tmp/runtime
# (rake runtime[x64-mingw-ucrt] writes a runtime there), and skips without
# them.
class CrossCompileTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  FIXTURE = File.join(ROOT, "test/fixtures/cpp_extension")

  # What the extension may load on each platform: Ruby's DLL and Windows',
  # and on ARM64 the C++ library that the runtime contains.
  CXX = { "x64-mingw-ucrt" => [], "aarch64-mingw-ucrt" => ["libc++.dll", "libunwind.dll"] }.freeze

  def setup
    @computer = Fledge::Platform.local
    @runtimes = ENV.fetch("FLEDGE_RUNTIME_DIR", File.join(ROOT, "tmp/runtime"))
    needed = [@computer, *CXX.keys].map { |platform| Fledge::Runtimes.kit_name(platform) }
    needed << File.basename(Fledge::LlvmMingw::Pin.of(@computer, Fledge::LlvmMingw::PINS).url) unless @computer.musl?
    lacking = needed.reject { |name| File.file?(File.join(@runtimes, name)) }
    skip "#{@runtimes} has no #{lacking.join(' or ')}" unless lacking.empty?

    why = Fledge::LlvmMingw.problem(@computer)
    skip why if why
    skip "fledge build compiles for #{@computer} here" if @computer.windows?
    @dir = File.realpath(Dir.mktmpdir)
  end

  def teardown
    FileUtils.rm_rf(@dir) if @dir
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

  def test_an_extension_compiles_for_both_processors_and_twice_alike
    CXX.each do |target, libraries|
      bytes, said = built(target, "first")

      binary = Fledge::Binary.parse("census.so" => bytes).fetch("census.so")
      assert binary.for?(Fledge::Platform.find(target).cpu), target
      others = binary.needed.grep_v(/\A(?:KERNEL32\.dll|api-ms-win-.*|\w+-ucrt-ruby\d+\.dll)\z/i)
      assert_empty others - libraries, target
      assert_match(/^Compiling census \S+ for #{target} with llvm-mingw \d+$/, said)
      refute_includes bytes, @dir.b
      assert_equal bytes, built(target, "second").first, target
    end
  end
end
