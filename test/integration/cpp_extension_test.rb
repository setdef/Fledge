# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/shared_builds"
require "open3"
require "stringio"

# fledge build compiling test/fixtures/cpp_extension, a path gem whose
# C++ extension uses the C++ standard library (a std::map, and the
# std::out_of_range and std::invalid_argument it catches), against the real
# runtime's own Ruby, and the built app printing what ruby main.rb prints,
# with the C++ runtime of the platform linked as docs/reference/fledge-kdl.md
# says of a library every computer has: no fledge.kdl lists it, and the
# build refuses nothing. On x64 Windows, where no computer without MSYS2 has
# GCC's, the extension has it linked in (NativeBuild::GccRuntime), as on
# musl Linux, where no computer need have libstdc++.so.6, and on ARM64
# Windows the runtime has LLVM's.
#
# It needs the runtime, as test/integration/native_build_test.rb finds it,
# and a C++ compiler. Without a runtime it skips, unless
# FLEDGE_REQUIRE_RUNTIME is set, as CI sets it.
class CppExtensionTest < Minitest::Test
  FIXTURE = File.expand_path("../fixtures/cpp_extension", __dir__)

  # The C++ runtime each system's compiler links an extension against, by
  # Platform#libraries, as the compiled file names it: libstdc++ on Linux
  # with glibc, libc++ on macOS and ARM64 Windows. On x64 Windows it
  # imports none, and on musl Linux it needs no libstdc++.so.6. fledge-kdl.md lists libstdc++.so.6 among the
  # libraries every Linux distribution has, and Linkage takes
  # anything in /usr/lib as macOS's own.
  CXX_RUNTIMES = { "linux" => "libstdc++.so.6", "darwin" => "/usr/lib/libc++.1.dylib", "windows-arm64" => "libc++.dll" }.freeze

  # What ruby main.rb prints, with the gem's extension compiled for the
  # Ruby that runs it.
  EXPECTED = <<~TEXT
    CppExtension counts cat 1, hat 1, saw 1, the 2, finds 2 of the and nil of dog
    CppExtension raises ArgumentError, no words, for a text of no words
  TEXT

  def setup
    @platform = Fledge::Platform.local
    @runtimes = ENV.fetch("FLEDGE_RUNTIME_DIR", File.expand_path("../../tmp/runtime", __dir__))
    name = Fledge::Runtimes.file_name(@platform)
    need("no #{name} in #{@runtimes}; run bundle exec rake runtime") unless File.file?(File.join(@runtimes, name))
  rescue Fledge::Error => e
    need(e.message)
  end

  def need(message)
    flunk message if ENV["FLEDGE_REQUIRE_RUNTIME"]
    skip message
  end

  def test_the_built_app_prints_what_ruby_prints_and_exits_with_the_status_it_is_given
    folder = built
    scrubbed = ENV.keys.grep(Fledge::NativeBuild::SCRUBBED).to_h { |name| [name, nil] }
    out, ran = Open3.capture2e(environment.merge(scrubbed), File.join(folder, @platform.executable("CppExtension")), "3",
      unsetenv_others: true)

    assert_equal 3, ran.exitstatus, out
    assert_equal EXPECTED, out
  end

  def test_the_extension_links_the_platforms_cxx_runtime_with_nothing_listed
    refute_path_exists File.join(FIXTURE, "fledge.kdl")
    compiled = Dir.glob(File.join(built, "app", "gems", "census", "lib", "census", "census.{so,bundle}"))
    assert_equal 1, compiled.size, compiled.inspect

    needed = readers { |readers| Fledge::Binary.read(compiled, readers:).fetch(compiled.first).needed }

    runtime = CXX_RUNTIMES[@platform.libraries]
    return assert_includes(needed, runtime) if runtime

    assert_empty needed.grep(Fledge::Linkage::GCC_RUNTIME)
    refute_includes needed, "libstdc++.so.6"
  end

  # GCC's static libraries are in the build's copy of the runtime alone:
  # the one static library in an app is Ruby's own, which an app's mkmf
  # links its checks against.
  def test_the_app_holds_no_static_library_but_rubys_own
    libraries = Dir.glob("**/*.a", base: built).reject { |path| File.basename(path).match?(Fledge::Assembly::RuntimeFolder::RUBYS_OWN_LIBRARY) }

    assert_empty libraries
  end

  # The environment of a computer with none of the developer's tools: on
  # Windows its PATH leads to Windows alone, so that no C++ runtime of an
  # MSYS2 on this computer can load.
  private def environment
    return { "PATH" => ENV.fetch("PATH") } unless @platform.windows?

    root = ENV.fetch("SystemRoot")
    { "SystemRoot" => root, "PATH" => File.join(root, "System32") }
  end

  # Yields what reads this platform's compiled files: on Windows, the
  # runtime's own llvm-readobj, as fledge build uses it.
  private def readers
    return yield Fledge::Binary::Readers.local(@platform.libraries) unless @platform.windows?

    Dir.mktmpdir do |dir|
      contents = Fledge::RuntimeContents.read(File.join(@runtimes, Fledge::Runtimes.file_name(@platform)))
      yield Fledge::Binary::Readers.local(@platform.libraries, readobj: contents.tool("llvm-readobj.exe", into: dir))
    end
  end

  # The folder fledge build wrote for the fixture, built once for every
  # test of the run (SharedBuilds).
  private def built
    SharedBuilds.current.fetch("cpp_extension #{@platform}") do |work|
      err = StringIO.new
      env = ENV.to_h.merge("FLEDGE_RUNTIME_DIR" => @runtimes, "XDG_CACHE_HOME" => File.join(work, "cache"))
      status = Fledge::CLI::Build.new(out: StringIO.new, err:, env:).call(["-o", File.join(work, "dist"), FIXTURE])

      assert_equal 0, status, err.string
      [File.join(work, "dist", "CppExtension-#{@platform}")]
    end.first
  end
end
