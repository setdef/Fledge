# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/debian_package"
require_relative "support/musl_toolchain"
require "fledge/linux_system_files"
require "fledge/llvm_mingw"
require "yaml"

# Fledge::LinuxSystemFiles: where the system's files that a gem for Linux
# compiles against come from, and that they are unpacked once, with a
# stand-in for the packages and for llvm-mingw's ar.
class LinuxSystemFilesTest < Minitest::Test
  def setup
    @dir = File.realpath(Dir.mktmpdir)
    @folder = File.join(@dir, "folder")
    @platform = Fledge::Platform.find("x86_64-linux")
    computer = Fledge::Platform.local
    StandInProgram.write(File.join(@dir, "mingw", "bin", computer.executable("llvm-ar")), DebianPackage::LLVM_AR)
    @llvm_mingw = Fledge::LlvmMingw.new(File.join(@dir, "mingw"), version: "1", computer:)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def fetch(pins, platform = @platform, triple: "#{platform.cpu}-linux-gnu")
    runtimes = Fledge::Runtimes.new(folder: @folder, cache_home: File.join(@dir, "cache"))
    Fledge::LinuxSystemFiles.fetch(platform, triple:, llvm_mingw: @llvm_mingw, runtimes:, pins:)
  end

  def test_the_packages_are_unpacked_once_into_the_cache
    pins = DebianPackage.write(@folder, @platform)
    first = fetch(pins)
    FileUtils.rm(File.join(@folder, "one.deb"))

    assert_equal "int one;\n", File.read(File.join(first.root, "usr", "include", "one.h"))
    assert_equal [first.root, ["--sysroot=#{first.root}"]], [fetch(pins).root, fetch(pins).options]
    assert first.root.start_with?(File.join(@dir, "cache", "fledge", "runtimes", "tools"))
  end

  # A program that a gem's build leaves for ARM64 starts by Fledge's code, as
  # glibc 2.28's is under a license that not every app may hold.
  def test_a_program_for_arm64_starts_by_code_that_any_app_may_hold
    clang = "File.write(ARGV[ARGV.index(\"-o\") + 1], ARGV.join(\" \"))"
    StandInProgram.write(@llvm_mingw.program("clang"), clang)
    arm64 = Fledge::Platform.find("aarch64-linux")

    folder = File.join(fetch(DebianPackage.write(@folder, arm64), arm64).root, "usr", "lib", "aarch64-linux-gnu")

    %w[crt1.o Scrt1.o].each do |name|
      assert_match(%r{\A--target=aarch64-linux-gnu .*-c \S+/linux_system_files/start\.c -o }, File.read(File.join(folder, name)))
    end
  end

  # Debugging information that GCC compressed stops the linker on Windows. And
  # rustc and Clang ask for the shared unwinder by name, which a Linux with
  # musl need not have.
  def test_musls_files_are_one_archive_in_which_the_static_unwinder_has_the_shared_ones_name
    musl = Fledge::Platform.find("x86_64-linux-musl")
    StandInProgram.write(@llvm_mingw.program("llvm-strip"), "File.write(ARGV[1], ARGV[0], mode: \"a\")")
    pins = MuslToolchain.write(@folder, musl)

    found = fetch(pins, musl, triple: "x86_64-linux-musl")

    assert_equal "static--strip-debug", File.read(File.join(found.root, "lib", "libstdc++.a"))
    assert_equal "GROUP ( -lgcc_eh -lgcc )\n", File.read(File.join(found.root, "lib", "libgcc_s.a"))
    assert_equal ["--sysroot=#{found.root}", "--gcc-toolchain=#{File.dirname(found.root)}"], found.options
    FileUtils.rm_rf([File.join(@folder, "musl.tar.gz"), File.join(@dir, "cache")])
    error = assert_raises(Fledge::Error) { fetch(pins, musl, triple: "x86_64-linux-musl") }
    assert_includes error.message, "It is 86.1 MB of musl and GCC's libraries that gems for x86_64-linux-musl compile against."
  end

  # A person copies them all at once.
  def test_the_folder_that_lacks_them_says_each_to_copy_and_how_much_they_are
    pins = DebianPackage.write(@folder, @platform, names: %w[one.deb two.deb three.deb])
    %w[one.deb three.deb].each { |name| FileUtils.rm(File.join(@folder, name)) }

    error = assert_raises(Fledge::Error) { fetch(pins) }

    assert_equal(%w[one.deb three.deb].map do |name|
      "FLEDGE_RUNTIME_DIR is #{@folder}, which has no #{name}: copy it there from https://example.com/pool/#{name}. " \
        "It is 1.5 MB of the 4.5 MB of Debian's files that gems for x86_64-linux compile against."
    end, error.message.lines(chomp: true))
  end

  # The packages of both processors have to come from one release of Debian,
  # but for ARM64's libgcc, over HTTPS, and only one of each is taken.
  def test_each_platform_has_the_same_packages_of_debian
    pins = YAML.safe_load_file(Fledge::LinuxSystemFiles::PINS).fetch("debian-for-gems")

    names = pins.transform_values { |files| files.map { |file| File.basename(file.fetch("url")).sub(/_(?:amd64|arm64)\.deb\z/, "").sub("libgcc-10-dev_10.2.1-6", "libgcc-8-dev_8.3.0-6") }.sort }
    assert_equal 1, names.values.uniq.size, names.inspect
    assert_equal %w[libc6 libc6-dev libgcc-8-dev libgcc1 libstdc++-8-dev libstdc++6 linux-libc-dev], names.values.first.map { |name| name[/\A[^_]+/] }.sort
    files = pins.values.flatten
    assert(files.all? { |file| file.fetch("url").start_with?("https://archive.debian.org/debian/pool/main/") && file.fetch("sha256").match?(/\A\h{64}\z/) })
  end
end
