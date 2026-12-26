# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/stand_in_program"
require_relative "../tasks/sealed_app"
require_relative "../tasks/step_inputs"
require "digest"
require "open3"
require "rubygems/package"
require "stringio"
require "zlib"

# The app tasks/sealed_app.rb has this computer's rcodesign seal for a Mac
# to judge, with a stand-in for rcodesign, and the files its CI check reads.
class SealedAppTest < Minitest::Test
  # Writes, in the bundle it signs, a list of sealed files that holds none.
  STAND_IN = <<~'RUBY'
    require "fileutils"
    exit if ARGV == ["--version"]
    if ARGV.last.end_with?(".app")
      signature = File.join(ARGV.last, "Contents", "_CodeSignature")
      FileUtils.mkdir_p(signature)
      File.binwrite(File.join(signature, "CodeResources"), "\t<key>files2</key>\n\t<dict>\n\t</dict>\n")
    end
  RUBY

  ROOT = File.expand_path("..", __dir__)

  def setup
    @dir = File.realpath(Dir.mktmpdir)
    @releases = File.join(@dir, "releases")
    @folder = File.join(@dir, "folder")
    FileUtils.mkdir_p(@releases)
    @computer = Fledge::Platform.local
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # A file that pins a release of the stand-in in @releases for this
  # computer.
  def pins
    top = File.join(@dir, "release", "apple-codesign-9.9.9-here")
    StandInProgram.write(File.join(top, @computer.executable("rcodesign")), STAND_IN)
    archive = File.join(@releases, "rcodesign-9.9.9.tar.gz")
    Fledge::Archive.pack(top, to: archive)
    build = { "url" => "https://example.com/rcodesign-9.9.9.tar.gz", "sha256" => Digest::SHA256.file(archive).hexdigest, "size" => 1 }
    path = File.join(@dir, "pins.yml")
    File.write(path, { "rcodesign" => { "version" => "9.9.9", "hosts" => { Fledge::Rcodesign.build_for(@computer) => build } } }.to_yaml)
    path
  end

  # The archive of an app sealed on a disk that keeps links, or doesn't.
  def sealed(keeps_links:)
    pinned = pins
    app = SealedApp.new(keeps_links:, log: StringIO.new)
    app.fetch(@folder, runtimes: Fledge::Runtimes.new(folder: @releases), pins: pinned)
    archive = File.join(@dir, "sealed.tar.gz")
    app.seal(@folder, to: archive, pins: pinned)
    archive
  end

  # The headers of +archive+, by each one's path in the bundle.
  # Fledge::Archive::Headers refuses a link whose target has "..", as a
  # bundle's have.
  def headers(archive)
    Zlib::GzipReader.open(archive) do |gzip|
      Gem::Package::TarReader.new(gzip).to_h { |entry| [entry.full_name.delete_prefix("Sealed/Sealed.app/Contents/"), entry.header] }
    end
  end

  # The list of sealed files in +archive+.
  def code_resources(archive)
    Fledge::Archive.unpack(archive, into: File.join(@dir, "unpacked"), only: ["Sealed/Sealed.app/Contents/_CodeSignature"])
    File.binread(File.join(@dir, "unpacked/Sealed/Sealed.app/Contents/_CodeSignature/CodeResources"))
  end

  def test_fetching_puts_the_pinned_archive_in_the_folder_under_the_name_its_release_gives_it
    SealedApp.new(log: StringIO.new).fetch(@folder, runtimes: Fledge::Runtimes.new(folder: @releases), pins:)

    assert_equal ["rcodesign-9.9.9.tar.gz"], Dir.children(@folder)
  end

  # A Windows disk keeps no link and no executable bit, so the archive the
  # Mac unpacks takes both from what the seal knows.
  def test_the_archive_holds_the_links_and_programs_of_a_disk_that_keeps_no_link
    archive = sealed(keeps_links: false)

    found = headers(archive)
    assert_equal(["../Resources/app", "../Resources/bin"], found.values_at("MacOS/app", "MacOS/bin").map(&:linkname))
    assert_equal([0o755, 0o755], found.values_at("MacOS/Sealed", "Resources/bin/helper").map(&:mode))
    assert_includes code_resources(archive), "<key>MacOS/app</key>"
  end

  # ci.yml reuses the pass of a check whose files have not changed, and the
  # seal's are listed by hand (StepInputs::SEAL), so this holds the list to
  # what the task loads. version.rb is left out: it changes with each
  # release, and no seal reads it.
  def test_the_check_reads_every_file_of_this_repository_the_task_loads
    script = 'require "./tasks/sealed_app"; require "plist"; puts $LOADED_FEATURES'
    out, status = Open3.capture2(RbConfig.ruby, "-e", script, chdir: ROOT)
    assert_predicate status, :success?
    loaded = out.lines(chomp: true).filter_map { |path| path.delete_prefix("#{ROOT}/") if path.start_with?("#{ROOT}/lib/", "#{ROOT}/tasks/") }

    listed = StepInputs::SEAL.flat_map { |glob| Dir.glob(glob, base: ROOT) }

    assert_empty loaded - listed - ["lib/fledge/version.rb"]
  end
end
