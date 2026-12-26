# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/runtime_builder"

# RuntimeBuilder::Makensis, which builds NSIS's compiler for the computers
# that build a Windows app, with a builder that writes down the commands it
# would run in place of running them.
class MakensisBuildTest < Minitest::Test
  SOURCES = YAML.safe_load_file(File.expand_path("../runtime/sources.yml", __dir__))
  NSIS = SOURCES.dig("nsis", "version")
  ZLIB = SOURCES.dig("appimage-zlib", "version")

  # Stands in for the builder: answers a download with the pin's file name,
  # writes the program SCons would, and answers for it as +says+.
  class Commands
    attr_reader :platform, :ran, :sources

    def initialize(name, sources: SOURCES, says: "v#{NSIS}\n")
      @platform = Fledge::Platform.find(name)
      @sources = sources
      @says = says
      @ran = []
    end

    def fetch(url, _sha256) = File.basename(url)

    def run(*command, chdir: nil, **)
      @ran << command
      return unless command.include?("makensis")

      program = File.join(chdir, "build/urelease/makensis/makensis")
      FileUtils.mkdir_p(File.dirname(program))
      File.write(program, "makensis")
    end

    def capture(*command)
      @ran << command
      @says
    end

    # The command that ran SCons, with its environment before it.
    def scons = @ran.find { |command| command.include?("makensis") }
  end

  def setup
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  # The archive that a build with +commands+ writes, unpacked.
  def built(commands)
    archive = RuntimeBuilder::Makensis.new(builder: commands, build_dir: File.join(@dir, "work")).call(File.join(@dir, "makensis.tar.gz"))
    folder = Fledge::Archive.unpack(archive, into: File.join(@dir, "unpacked"))
    File.join(folder, "fledge-makensis-#{commands.platform}")
  end

  def test_the_archive_holds_the_program_and_its_notices
    folder = built(Commands.new("arm64-darwin"))

    assert_equal %w[NOTICES.txt makensis], Dir.children(folder).sort
    assert_equal "makensis", File.read(File.join(folder, "makensis"))
    member = Fledge::Archive::Headers.read(File.join(@dir, "makensis.tar.gz")).find { |entry| entry.path.end_with?("/makensis") }
    assert_equal 0o755, member.mode unless Gem.win_platform?
  end

  # NSIS's defaults, but for its version, which it would otherwise take
  # from the day, and SOURCE_DATE_EPOCH, from which it defines a constant.
  def test_it_is_built_with_nsis_default_options_at_the_pinned_version
    commands = Commands.new("arm64-darwin")
    built(commands)
    environment, _, scons, *options = commands.scons

    assert_equal({ "SOURCE_DATE_EPOCH" => nil }, environment)
    assert_equal File.join(@dir, "work/scons/scripts/scons.py"), scons
    assert_includes options, "VERSION=#{NSIS}"
    assert_empty(options.grep(/NSIS_/))
  end

  def test_on_a_mac_it_runs_on_every_macos_that_fledges_apps_do
    commands = Commands.new("arm64-darwin")
    built(commands)

    assert_includes commands.scons, "APPEND_LINKFLAGS=-mmacosx-version-min=#{Fledge::Platform::MACOS_MINIMUM}"
  end

  def test_on_linux_it_links_every_library_statically
    commands = Commands.new("x86_64-linux-musl")
    built(commands)

    assert_includes commands.scons, "APPEND_LINKFLAGS=-static -Wl,--wrap=iconv_open #{File.join(@dir, 'work/iconv.o')}"
    assert_includes commands.scons, "APPEND_LIBPATH=#{File.join(@dir, 'work/prefix/lib')}"
  end

  # The CPL-1.0 asks that a person who is given the program be told where
  # its source is.
  def test_its_notices_say_where_its_source_is_and_hold_each_license
    mac = File.read(File.join(built(Commands.new("arm64-darwin")), "NOTICES.txt"))
    bundle = RuntimeBuilder.new(platform: Fledge::Platform.find("x64-mingw-ucrt")).published(version: "VERSION").fetch(:sources)

    assert_includes mac, "/releases/download/vVERSION/#{bundle}\n"
    assert_includes mac, "COMMON PUBLIC LICENSE VERSION 1.0"
    refute_includes mac, "musl"
  end

  def test_on_linux_its_notices_list_what_it_links
    notices = File.read(File.join(built(Commands.new("aarch64-linux-musl")), "NOTICES.txt"))

    ["zlib, linked into it\n  Version: #{ZLIB}\n", "=== zlib/LICENSE", "=== musl/COPYRIGHT", "GPL-3.0-or-later WITH GCC-exception-3.1"].each { |text| assert_includes notices, text }
  end

  def test_a_program_of_another_version_is_refused
    error = assert_raises(RuntimeError) { built(Commands.new("arm64-darwin", says: "25-Dec-2026.cvs\n")) }

    assert_includes error.message, "says it is NSIS 25-Dec-2026.cvs, not v#{NSIS}"
    refute_path_exists File.join(@dir, "makensis.tar.gz")
  end

  def test_every_part_is_under_a_license_that_outfit_ruled_on
    %w[arm64-darwin x86_64-linux-musl].each do |name|
      RuntimeBuilder::Makensis.new(builder: Commands.new(name), build_dir: @dir).parts.each do |part|
        assert LicenseAudit.ruling(part.license), "#{part.name}: #{part.license}"
      end
    end
  end

  # One file serves every C library of a Linux processor.
  def test_a_release_publishes_one_for_each_computer_that_builds_a_windows_app
    published = RuntimeBuilder.release_assets(version: "1.2.3").grep(/makensis/)

    assert_equal %w[aarch64-linux-musl arm64-darwin x86_64-linux-musl].map { |name| "fledge-makensis-1.2.3-#{name}.tar.gz" }, published
    Fledge::Platform.names.map { |name| Fledge::Platform.find(name) }.reject(&:windows?).each do |computer|
      assert_includes published, Fledge::Runtimes.makensis_name(computer, version: "1.2.3")
    end
  end
end
