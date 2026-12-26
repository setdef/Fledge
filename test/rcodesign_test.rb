# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/stand_in_program"
require "fledge/mac_bundle"
require "fledge/rcodesign"
require "digest"
require "json"

# Fledge::Rcodesign: which build of rcodesign each computer runs, where it
# comes from, and what it is asked to do, with a stand-in for the program
# that writes down how it was run.
class RcodesignTest < Minitest::Test
  LINUX = Fledge::Platform.find("x86_64-linux")

  # Writes each run's arguments, folder, and RCODESIGN_ variables to
  # runs.json beside its configuration file, and, when it signs a bundle, the
  # list of the files it sealed, which here is none.
  STAND_IN = <<~'RUBY'
    require "fileutils"
    require "json"
    exit(ENV["STAND_IN_FAILS"] ? 3 : 0) if ARGV == ["--version"]
    config = ARGV[ARGV.index("--config-file") + 1]
    log = File.join(File.dirname(config), "runs.json")
    runs = File.exist?(log) ? JSON.parse(File.read(log)) : []
    runs << { "arguments" => ARGV, "folder" => Dir.pwd, "variables" => ENV.keys.grep(/\ARCODESIGN_/i), "config" => File.read(config) }
    File.write(log, JSON.generate(runs))
    if ARGV.last.end_with?(".app")
      signature = File.join(ARGV.last, "Contents", "_CodeSignature")
      FileUtils.mkdir_p(signature)
      File.binwrite(File.join(signature, "CodeResources"), "\t<key>files2</key>\n\t<dict>\n\t</dict>\n")
    end
  RUBY

  def setup
    @dir = File.realpath(Dir.mktmpdir)
    @work = File.join(@dir, "work")
    @folder = File.join(@dir, "folder")
    FileUtils.mkdir_p([@work, @folder])
    @computer = Fledge::Platform.local
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # A release of the stand-in in @folder, and a file that pins it for this
  # computer.
  def release(program = "rcodesign")
    top = File.join(@dir, "release", "apple-codesign-9.9.9-here")
    StandInProgram.write(File.join(top, @computer.executable(program)), STAND_IN)
    archive = File.join(@folder, "rcodesign-9.9.9.tar.gz")
    Fledge::Archive.pack(top, to: archive)
    pins = File.join(@dir, "pins.yml")
    build = { "url" => "https://example.com/rcodesign-9.9.9.tar.gz", "sha256" => Digest::SHA256.file(archive).hexdigest, "size" => 10_704_555 }
    hosts = { Fledge::Rcodesign.build_for(@computer) => build }
    File.write(pins, { "rcodesign" => { "version" => "9.9.9", "hosts" => hosts } }.to_yaml)
    pins
  end

  def fetch(pins, env: {})
    Fledge::Rcodesign.fetch(@computer, runtimes: Fledge::Runtimes.new(folder: @folder), work: @work, env:, pins:)
  end

  def bundle
    identity = Fledge::Identity.new(name: "Hello Window", kind: "windowed", identifier: "com.example.HelloWindow", version: "1.0", publisher: nil,
      copyright: nil, icon: nil, description: nil, long_description: nil, homepage: nil, file_associations: [])
    Fledge::MacBundle.new(identity, folder: File.join(@dir, "out"))
  end

  def runs
    JSON.parse(File.read(File.join(@work, "runs.json")))
  end

  def test_it_seals_the_bundle_ad_hoc_and_leaves_what_is_inside_as_it_is
    rcodesign = fetch(release, env: { "RCODESIGN_PEM_FILE" => "key.pem", "PATH" => "/bin" })

    rcodesign.call(bundle)

    run, = runs
    config = File.join(@work, "rcodesign.toml")
    assert_equal ["sign", "--config-file", config, "--timestamp-url", "none", "--exclude=**", bundle.path], run["arguments"]
    assert_equal [@work, [], ""], run.values_at("folder", "variables", "config")
  end

  # rcodesign reads keys from its variables, which an ad hoc signature takes
  # none of.
  def test_it_runs_with_none_of_its_variables
    ENV["RCODESIGN_STAND_IN"] = "1"

    fetch(release, env: ENV).call(bundle)

    assert_empty runs.first["variables"]
  ensure
    ENV.delete("RCODESIGN_STAND_IN")
  end

  # A disk that keeps no link leaves rcodesign none to list.
  def test_links_the_disk_lacks_are_added_to_the_list_and_the_program_signed_again
    FileUtils.mkdir_p(bundle.path)

    fetch(release).call(bundle, unwritten: { "MacOS/app" => "../Resources/app" })

    contents = File.join(bundle.path, "Contents")
    resources = File.join(contents, "_CodeSignature", "CodeResources")
    assert_includes File.binread(resources), "<key>MacOS/app</key>"
    identifier = %w[--binary-identifier com.example.HelloWindow]
    lists = %w[--info-plist-file Info.plist --code-resources-file _CodeSignature/CodeResources]
    assert_equal [*identifier, *lists, "MacOS/Hello Window"], runs.last["arguments"].drop(5)
    assert_equal contents, runs.last["folder"]
  end

  def test_an_archive_without_the_program_is_refused
    error = assert_raises(Fledge::Error) { fetch(release("other")) }

    assert_includes error.message, "#{File.join(@folder, 'rcodesign-9.9.9.tar.gz')} holds no #{@computer.executable('rcodesign')}\n"
    assert_includes error.message, "\nfledge build wrote no app, since it seals a Mac app's bundle with rcodesign."
  end

  # A build stops before it writes the app when the program can't run.
  def test_a_program_that_cannot_run_is_refused_as_it_is_fetched
    ENV["STAND_IN_FAILS"] = "1"

    error = assert_raises(Fledge::Error) { fetch(release) }

    assert_match(/\Arcodesign(\.exe)? failed/, error.message)
    assert_includes error.message, "or build on a Mac."
  ensure
    ENV.delete("STAND_IN_FAILS")
  end

  # rcodesign's Windows build needs a DLL that not every computer has.
  def test_windows_is_told_of_the_redistributable_and_no_other_computer_is
    windows = Fledge::Platform.find("aarch64-mingw-ucrt")

    there, here = [windows, LINUX].map do |computer|
      assert_raises(Fledge::Error) { Fledge::Rcodesign.advising(computer) { raise Fledge::Error, "failed" } }.message
    end

    assert_includes there, "https://aka.ms/vc14/vc_redist.x64.exe"
    refute_includes here, "Redistributable"
  end

  def test_the_folder_that_lacks_it_says_what_to_copy_there
    pins = release
    FileUtils.rm(File.join(@folder, "rcodesign-9.9.9.tar.gz"))

    error = assert_raises(Fledge::Error) { fetch(pins) }

    assert_equal "FLEDGE_RUNTIME_DIR is #{@folder}, which has no rcodesign-9.9.9.tar.gz: copy it there from " \
      "https://example.com/rcodesign-9.9.9.tar.gz. It is rcodesign 9.9.9 (10.7 MB), which seals a Mac app built without a Mac.",
      error.message.lines.first.chomp
  end

  # Every computer Fledge builds on but a Mac has a pinned build.
  def test_every_computer_but_a_mac_has_a_build_of_the_pinned_release
    pin = YAML.safe_load_file(Fledge::Rcodesign::PINS).fetch("rcodesign")
    computers = Fledge::Platform.names.map { |name| Fledge::Platform.find(name) }.reject { |platform| platform.os == "darwin" }

    computers.each do |computer|
      build = pin.fetch("hosts").fetch(Fledge::Rcodesign.build_for(computer))
      assert_includes build.fetch("url"), "/apple-codesign/#{pin.fetch('version')}/"
      assert_match(/\A\h{64}\z/, build.fetch("sha256"))
      assert_operator build.fetch("size"), :>, 1_000_000
    end
    assert_equal "x86_64-windows", Fledge::Rcodesign.build_for(Fledge::Platform.find("aarch64-mingw-ucrt"))
    assert_equal "aarch64-linux", Fledge::Rcodesign.build_for(Fledge::Platform.find("aarch64-linux-musl"))
  end
end
