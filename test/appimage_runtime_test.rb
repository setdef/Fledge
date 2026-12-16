# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/runtime_builder"

# RuntimeBuilder::AppImageRuntime, the recipe that builds AppImage's type
# 2 runtime from runtime/sources.yml's pins, with a builder that writes
# down the commands it would run in place of running them.
class AppImageRuntimeTest < Minitest::Test
  SOURCES = YAML.safe_load_file(File.expand_path("../runtime/sources.yml", __dir__))

  # Stands in for the builder: answers a download with the pin's file
  # name, and makes the folders and the program the real commands would.
  class Commands
    attr_reader :ran, :sources

    def initialize(sources)
      @sources = sources
      @ran = []
    end

    def platform
      Fledge::Platform.find("x86_64-linux")
    end

    def fetch(url, _sha256)
      File.basename(url)
    end

    def run(*command, chdir: nil, **)
      @ran << [command.reject { |part| part.is_a?(Hash) }, chdir]
      folder = command[command.index("-C") + 1] if command.first == "tar"
      FileUtils.mkdir_p(File.join(folder, "src", "runtime")) if folder&.end_with?("type2-runtime")
      File.binwrite(File.join(chdir, "runtime"), "\x7FELF\x02\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00runtime".b) if command[0, 2] == %w[make runtime]
    end

    def commands
      @ran.map(&:first)
    end
  end

  def setup
    @dir = Dir.mktmpdir
    @commands = Commands.new(SOURCES)
    @root = make_root
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def recipe(alpine: true, root: @root)
    RuntimeBuilder::AppImageRuntime.new(builder: @commands, build_dir: @dir, alpine:, root:)
  end

  # The files of the recipe's inputs, under a root of their own so that a
  # test can change one.
  RECIPE_FILES = %w[
    tasks/runtime_builder/appimage_runtime.rb
    .github/scripts/alpine-packages.sh
    .github/scripts/linux-runtime.sh
  ].freeze

  def make_root
    root = File.join(@dir, "root")
    RECIPE_FILES.each do |file|
      FileUtils.mkdir_p(File.dirname(File.join(root, file)))
      File.write(File.join(root, file), "# #{file}\n")
    end
    root
  end

  # Builds the runtime into a file of the temporary folder, as the build
  # that a later one would reuse.
  def built(**)
    output = File.join(@dir, "out", "appimage-runtime")
    recipe(**).call(output)
    output
  end

  # The runtime links musl statically, which only a musl system's
  # compiler does without a cross toolchain.
  def test_it_builds_only_in_alpine
    error = assert_raises(RuntimeError) { recipe(alpine: false).call(File.join(@dir, "out")) }

    assert_includes error.message, "Alpine"
    assert_empty @commands.ran
  end

  # The recipe builds in Alpine, whose platform, musl, is none Fledge
  # has a runtime for, so its builder is made for the platform named,
  # not for the computer's.
  def test_its_builder_is_for_the_platform_named_though_the_computer_is_musl
    builder = with_computer(Gem::Platform.new("aarch64-linux-musl")) { RuntimeBuilder.appimage_runtime_builder("aarch64-linux") }

    assert_equal "aarch64-linux", builder.platform.name
    assert_equal "aarch64-linux", builder.host.name
  end

  private def with_computer(platform)
    local = Gem::Platform.method(:local)
    Gem::Platform.define_singleton_method(:local) { platform }
    yield
  ensure
    Gem::Platform.define_singleton_method(:local, local)
  end

  # Windows has no executable bit and knows a program by its extension, so
  # File.executable? is false there for a file chmod made executable:
  # the mode the code asked chmod for is what these tests check.
  private def chmods_asked
    asked = []
    chmod = FileUtils.method(:chmod)
    FileUtils.define_singleton_method(:chmod) do |*arguments, **options|
      asked << arguments
      chmod.call(*arguments, **options)
    end
    yield
    asked
  ensure
    FileUtils.define_singleton_method(:chmod, chmod)
  end

  def test_it_writes_appimages_magic_bytes_into_the_program_it_links
    out = nil
    asked = chmods_asked { out = recipe.call(File.join(@dir, "out", "appimage-runtime")) }

    assert_equal "AI\x02".b, File.binread(out, 3, 8)
    assert_includes asked, [0o755, out]
  end

  # AppImage's build names the commit it built from as the runtime's
  # version, which --appimage-version prints and the license audit finds.
  def test_the_runtime_names_the_commit_its_source_is_at
    recipe.call(File.join(@dir, "out"))
    runtime = @commands.ran.find { |command, _| command[0, 2] == %w[make runtime] }.last

    assert_equal "https://github.com/AppImage/type2-runtime/commit/#{SOURCES.dig('appimage-runtime', 'commit')[0, 7]}",
      File.read(File.join(runtime, "version"))
  end

  # The libraries are runtime/sources.yml's pins, so moving a pin moves
  # what the runtime links: zlib is the one Ruby's extension links.
  def test_it_builds_each_library_from_its_pin
    recipe.call(File.join(@dir, "out"))
    unpacked = @commands.commands.select { |command| command.first == "tar" }.map { |command| command[2] }

    pins = [%w[appimage-runtime source], %w[appimage-zlib], %w[libfuse], %w[squashfuse]]

    assert_equal pins.map { |keys| File.basename(SOURCES.dig(*keys, "url")) }, unpacked
  end

  # libfuse is built as its authors release it: AppImage's patch to its
  # mount.c does not apply to libfuse 3.17 or later, and nothing patches
  # it in its place.
  def test_libfuse_is_built_unpatched
    recipe.call(File.join(@dir, "out"))

    assert_empty @commands.commands.select { |command| command.first == "patch" }
  end

  # libfuse runs fusermount3 from its bindir before it looks on PATH, so
  # its bindir is where a system keeps fusermount3, and not a folder of
  # the build's, which the computer that runs the AppImage need not have
  # and anyone there may make.
  def test_libfuse_looks_for_fusermount3_where_a_system_keeps_it
    recipe.call(File.join(@dir, "out"))
    setup, folder = @commands.ran.find { |command, _| command[0, 2] == %w[meson setup] }

    assert_includes setup, "--bindir=/usr/bin"
    assert_equal File.join(@dir, "sources", "libfuse"), folder
  end

  # squashfuse decompresses only what AppImage's runtime links, zlib and
  # zstd: an lzma, lzo, or lz4 it found on the build computer would leave
  # the runtime with a library its link does not name.
  def test_squashfuse_is_configured_with_only_the_decompressors_the_runtime_links
    recipe.call(File.join(@dir, "out"))
    configure = @commands.commands.find { |command| command.first == "./configure" && command.include?("--without-xz") }

    assert_includes configure, "--with-zlib=#{File.join(@dir, 'prefix')}"
    assert_includes configure, "--without-lzo"
    assert_includes configure, "--without-lz4"
  end

  def test_the_glibc_runtime_takes_the_appimage_runtime_its_script_built
    file = File.join(@dir, "built")
    File.binwrite(file, "\x7FELF".b)
    to = File.join(@dir, "stage", "tools", "appimage-runtime")

    asked = chmods_asked { RuntimeBuilder::GlibcRuntime.new(@commands).copy_appimage_runtime(to, file) }

    assert_equal "\x7FELF".b, File.binread(to)
    assert_equal [[0o755, to]], asked
  end

  # ADR 111: AppImage's runtime is in an opt-in runtime alone, so a default
  # runtime's build neither needs the program nor puts it in tools/, and an
  # opt-in runtime's build stops without it.
  def test_only_an_opt_in_glibc_runtime_takes_the_appimage_runtime
    stage = File.join(@dir, "stage")
    FileUtils.mkdir_p(stage)
    ENV.delete("FLEDGE_APPIMAGE_RUNTIME")

    linux = Fledge::Platform.find("x86_64-linux")
    RuntimeBuilder::GlibcRuntime.new(RuntimeBuilder.new(platform: linux)).finish(stage)
    refute_path_exists File.join(stage, "tools")

    error = assert_raises(RuntimeError) { RuntimeBuilder::GlibcRuntime.new(RuntimeBuilder.new(platform: linux, opt_in: true)).finish(stage) }
    assert_includes error.message, "FLEDGE_APPIMAGE_RUNTIME"
  end

  def test_the_glibc_runtime_refuses_to_build_without_an_appimage_runtime
    error = assert_raises(RuntimeError) do
      RuntimeBuilder::GlibcRuntime.new(@commands).copy_appimage_runtime(File.join(@dir, "tools"), nil)
    end

    assert_includes error.message, ".github/scripts/linux-runtime.sh"
  end

  # A program built from the inputs it would be built from now is the
  # one the next build uses, so that the build starts no container.
  def test_a_program_built_from_the_same_inputs_is_reused_and_says_so
    output = built

    out, = capture_io { assert recipe.reuse?(output) }

    assert_includes out, "reusing #{output}"
  end

  def test_a_missing_program_is_built
    out, = capture_io { refute recipe.reuse?(File.join(@dir, "none")) }

    assert_includes out, "none is not there"
  end

  def test_a_program_with_no_record_is_built
    output = built
    File.delete("#{output}.key.json")

    out, = capture_io { refute recipe.reuse?(output) }

    assert_includes out, "building, because it records no key"
  end

  # Each pin the program is built from names itself when it moves.
  {
    "source pins" => -> (sources) { sources.fetch("libfuse")["sha256"] = "0" * 64 },
    "Alpine image" => -> (sources) { sources.fetch("images").fetch("alpine-ruby")["image"] = "ruby:other@sha256:#{'0' * 64}" },
    "Alpine packages" => -> (sources) { sources.fetch("alpine-packages")["gcc"] = "0-r0" },
  }.each do |name, change|
    define_method(:"test_a_moved_pin_of_the_#{name.tr(' ', '_').downcase}_names_it") do
      output = built
      @commands = Commands.new(Marshal.load(Marshal.dump(SOURCES)).tap(&change))

      out, = capture_io { refute recipe.reuse?(output) }

      assert_includes out, "building, because its #{name} changed since it was built"
    end
  end

  # The pins of Ruby, of every other library, and of a release's
  # runtimes change no byte of this program.
  def test_a_pin_the_program_is_not_built_from_is_no_input
    output = built
    other = Marshal.load(Marshal.dump(SOURCES))
    other.fetch("ruby")["moved"] = true
    other.fetch("images").fetch("ubuntu-noble")["image"] = "ubuntu:other"
    @commands = Commands.new(other)

    capture_io { assert recipe.reuse?(output) }
  end

  RECIPE_FILES.each do |file|
    define_method(:"test_a_changed_#{file.gsub(/\W/, '_')}_names_the_recipe") do
      output = built
      File.write(File.join(@root, file), "# changed\n")

      out, = capture_io { refute recipe.reuse?(output) }

      assert_includes out, "building, because its recipe changed since it was built"
    end
  end

  def test_the_architecture_is_an_input
    output = built
    @commands.define_singleton_method(:platform) { Fledge::Platform.find("aarch64-linux") }

    out, = capture_io { refute recipe.reuse?(output) }

    assert_includes out, "building, because its build changed since it was built"
  end

  # A program a disk or a crash changed is not the one that was built.
  def test_a_program_that_is_not_the_one_recorded_is_built
    output = built
    File.binwrite(output, "cut short")

    out, = capture_io { refute recipe.reuse?(output) }

    assert_includes out, "building, because it is not the program that was built"
  end

  # A build that fails or is stopped leaves neither a program nor a
  # record, so that no later build takes what it left.
  def test_a_failed_build_leaves_no_program_a_later_build_takes
    output = built
    run = @commands.method(:run)
    @commands.define_singleton_method(:run) do |*command, **options|
      raise "make failed" if command[0, 2] == %w[make runtime]

      run.call(*command, **options)
    end

    assert_raises(RuntimeError) { recipe.call(output) }

    refute_path_exists output
    refute_path_exists "#{output}.key.json"
    capture_io { refute recipe.reuse?(output) }
  end

  # The record is written once the program is whole, and the program's
  # SHA-256 is in it.
  def test_the_record_is_written_after_the_program
    output = built
    record = JSON.parse(File.read("#{output}.key.json"))

    assert_equal Digest::SHA256.file(output).hexdigest, record.fetch("sha256")
    assert_equal %w[Alpine\ image Alpine\ packages build recipe source\ pins toolchain], record.fetch("parts").keys.sort
  end
end
