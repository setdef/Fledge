# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/stand_in_program"
require "digest"
require "fledge/llvm_mingw"
require "yaml"

# Fledge::LlvmMingw: which computers a build of llvm-mingw runs on, where it
# comes from, and what of it is kept, with a stand-in for its compiler.
class LlvmMingwTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  # A few of the paths of release 20261215, of each kind that is unpacked
  # or left packed.
  KEPT = %w[
    x86_64-w64-mingw32/lib/libc++.a
    x86_64-w64-mingw32/lib/libkernel32.a
    aarch64-w64-mingw32/lib/libunwind.a
    generic-w64-mingw32/include/windows.h
    lib/clang/23/lib/windows/libclang_rt.builtins-x86_64.a
  ].freeze
  PACKED = %w[
    x86_64-w64-mingw32/lib/libc++.dll.a
    aarch64-w64-mingw32/lib/libunwind.dll.a
    x86_64-w64-mingw32/lib/libwinpthread.dll.a
    i686-w64-mingw32/lib/libc++.a
    armv7-w64-mingw32/include/windows.h
    lib/clang/23/lib/windows/libclang_rt.builtins-i386.a
    lib/clang/23/lib/windows/libclang_rt.builtins-arm.a
    lib/liblldb.23.1.8.dylib
    bin/clangd
  ].freeze

  def setup
    @dir = File.realpath(Dir.mktmpdir)
    @folder = File.join(@dir, "folder")
    @computer = Fledge::Platform.local
    @log = StringIO.new
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # A release whose compiler runs +source+, in @folder, and a file that
  # pins it for this computer.
  def release(source = "puts 'clang'")
    top = File.join(@dir, "release", "llvm-mingw-1-here")
    StandInProgram.write(File.join(top, "bin", @computer.executable("clang")), source)
    [*KEPT, *PACKED].each do |path|
      FileUtils.mkdir_p(File.dirname(File.join(top, path)))
      File.write(File.join(top, path), path)
    end
    FileUtils.mkdir_p(@folder)
    archive = Fledge::Archive.pack(top, to: File.join(@folder, "llvm-mingw-1.tar.gz"))
    build = { "url" => "https://example.com/llvm-mingw-1.tar.gz", "sha256" => Digest::SHA256.file(archive).hexdigest, "size" => 84_086_044 }
    pins = File.join(@dir, "pins.yml")
    File.write(pins, { "llvm-mingw-for-gems" => { "version" => "1", "hosts" => { @computer.name => build } } }.to_yaml)
    pins
  end

  def fetch(pins)
    Fledge::LlvmMingw.fetch(@computer, runtimes: Fledge::Runtimes.new(folder: @folder, cache_home: File.join(@dir, "cache")), log: @log, pins:)
  end

  def test_what_no_build_uses_and_the_shared_librarys_link_files_stay_packed
    found = fetch(release)

    assert_equal "1", found.version
    KEPT.each { |path| assert_path_exists File.join(found.folder, path) }
    PACKED.each { |path| refute_path_exists File.join(found.folder, path) }
  end

  # The archive can go once it is unpacked: the next build reads nothing of
  # it.
  def test_it_is_unpacked_once
    pins = release
    first = fetch(pins)
    FileUtils.rm_rf(@folder)

    second = fetch(pins)

    assert_equal first.folder, second.folder
    assert_equal 1, @log.string.scan("Unpacking llvm-mingw-1.tar.gz").size, @log.string
  end

  # A build stopped as it unpacked leaves a folder that is not whole, which
  # the next one doesn't take.
  def test_a_folder_left_half_unpacked_is_not_used
    pins = release
    folder = fetch(pins).folder
    FileUtils.rm_rf(folder)
    FileUtils.mkdir_p("#{folder}.part/llvm-mingw-1-here")

    assert_path_exists File.join(fetch(pins).folder, KEPT.first)
    refute_path_exists "#{folder}.part"
  end

  def test_one_that_cannot_run_is_refused_naming_where_it_is
    error = assert_raises(Fledge::Error) { fetch(release("warn 'libzstd.so.1: cannot open shared object file'\nexit 127")) }

    assert_includes error.message, "libzstd.so.1: cannot open shared object file"
  end

  def test_the_folder_that_lacks_it_says_what_to_copy_there_and_its_size
    pins = release
    FileUtils.rm(File.join(@folder, "llvm-mingw-1.tar.gz"))

    error = assert_raises(Fledge::Error) { fetch(pins) }

    assert_includes error.message, "copy it there from https://example.com/llvm-mingw-1.tar.gz. It is llvm-mingw 1 (84.1 MB), which compiles gems for Windows"
  end

  # The release's programs for Linux were built on Ubuntu 22.04.
  def test_a_computer_no_build_of_it_runs_on_is_told_why
    answers = [["x86_64-linux", "2.34"], ["x86_64-linux", "2.28"], ["aarch64-linux-musl", nil], ["arm64-darwin", nil], ["x64-mingw-ucrt", nil]].map do |name, glibc|
      Fledge::LlvmMingw.problem(Fledge::Platform.find(name), glibc:)
    end

    assert_equal [
      nil,
      "llvm-mingw, which compiles for Windows, needs glibc 2.34 or newer, and this computer has glibc 2.28.",
      "llvm-mingw, which compiles for Windows, has no build that runs on Linux with musl.",
      nil,
      nil,
    ], answers
  end

  # One release compiles the launcher and the gems of an app, and the pin
  # watch moves the two pins together.
  def test_it_is_the_release_that_compiles_the_launcher
    launcher = YAML.safe_load_file(File.join(ROOT, "runtime", "sources.yml")).fetch("llvm-mingw")
    gems = YAML.safe_load_file(Fledge::LlvmMingw::PINS).fetch("llvm-mingw-for-gems")

    assert_equal launcher, gems.merge("hosts" => gems.fetch("hosts").transform_values { |build| build.except("size") })
    upstream = YAML.safe_load_file(File.join(ROOT, "runtime", "upstreams.yml")).dig("watched", "llvm-mingw", "pins")
    assert_equal %w[llvm-mingw llvm-mingw-for-gems], upstream
  end
end
