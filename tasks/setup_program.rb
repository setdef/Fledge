# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require "yaml"
require_relative "download_cache"
require_relative "../lib/fledge/entry"
require_relative "../lib/fledge/icon"
require_relative "../lib/fledge/identity"
require_relative "../lib/fledge/makensis"
require_relative "../lib/fledge/nsis"
require_relative "../lib/fledge/platform"
require_relative "../lib/fledge/runtimes"

# The setup programs of one app that this computer's makensis writes, as
# fledge build does, for CI to compare with those that NSIS's own makensis
# writes on Windows: with the same bytes, they install, run, and uninstall
# as those do.
#
#   ruby tasks/setup_program.rb fetch FOLDER RUNTIMES   gathers NSIS's release, and
#                                                       this computer's makensis from RUNTIMES
#   ruby tasks/setup_program.rb write FOLDER OUT        writes, with no network
#   ruby tasks/setup_program.rb compare EXPECTED OUT... holds each folder to EXPECTED
#
# write takes everything from FOLDER and loads no gem, so that it runs in
# an Alpine image too.
class SetupProgram
  ROOT = File.expand_path("..", __dir__)

  # The setup program of each kind of runtime, by its file's name.
  COMPRESSORS = { "default-setup.exe" => Fledge::Nsis::COMPRESSOR, "optin-setup.exe" => Fledge::Nsis::OPT_IN_COMPRESSOR }.freeze

  # The time of every file of the app and of NSIS's plug-ins, which a setup
  # program holds.
  WRITTEN = Time.utc(2026, 1, 2, 3, 4, 6)

  NAME = "Setup Program $1 é"

  # Two folders that should hold the same setup programs do not.
  class Mismatch < StandardError; end

  # Raises Mismatch, naming each file, unless each of +others+ holds the
  # setup programs that +expected+ does, byte for byte.
  def self.compare(expected, *others)
    others.each do |folder|
      differing = COMPRESSORS.keys.reject { |name| FileUtils.compare_file(File.join(expected, name), File.join(folder, name)) }
      raise Mismatch, "#{folder} holds other bytes than #{expected} in #{differing.join(' and ')}" unless differing.empty?
    end
  end

  # +computer+ is the Fledge::Platform that writes.
  def initialize(computer: Fledge::Platform.local, log: $stderr)
    @computer = computer
    @log = log
  end

  # Puts into +folder+ the NSIS of the release that runtime/sources.yml
  # pins, as a runtime's tools folder holds it, and, but on Windows, the
  # makensis for this computer in the folder +runtimes+, which a build of
  # its runtime left.
  def fetch(folder, runtimes)
    pin = YAML.safe_load_file(File.join(ROOT, "runtime", "sources.yml")).fetch("nsis")
    release = DownloadCache.new(DownloadCache.folder).fetch(*pin.fetch("binary").values_at("url", "sha256"))
    FileUtils.mkdir_p(folder)
    unzip(release, folder)
    nsis = File.join(folder, "nsis")
    File.rename(File.join(folder, "nsis-#{pin.fetch('version')}"), nsis)
    date(nsis)
    FileUtils.cp(File.join(runtimes, Fledge::Runtimes.makensis_name(@computer)), folder) unless @computer.windows?
  end

  # Writes each of COMPRESSORS' setup programs into +out+, with what #fetch
  # put into +folder+.
  def write(folder, out)
    FileUtils.mkdir_p(out)
    Dir.mktmpdir do |work|
      makensis = Fledge::Makensis.fetch(@computer, runtimes: Fledge::Runtimes.new(folder:, unchecked: true, log: @log), work:) unless @computer.windows?
      app = File.join(work, "app")
      lay_out(app)
      COMPRESSORS.each do |name, compressor|
        Fledge::Nsis.new(identity:, folder: app, platform: Fledge::Platform.find("x64-mingw-ucrt"), to: File.join(out, name), compressor:,
          license: "You may use this app.\n").write(folder, makensis:)
      end
    end
  end

  # An app with what a file's name and place can hold that the systems may
  # treat otherwise, more bytes than a compressor reads at once, and
  # fledge.cfg's Visual C++ runtime, for the script's longest section.
  private def lay_out(app)
    [
      Fledge::Entry.file("#{NAME}.exe", "MZ"),
      Fledge::Entry.file("fledge.cfg", "entry = main.rb\nvisual_c_runtime = vcruntime140.dll\n"),
      Fledge::Entry.file("app/a file's $name.txt", "text\n" * 1000),
      Fledge::Entry.file("app/漢字 Ünï.txt", ""),
      Fledge::Entry.file("app/B.bin", Random.new(1).bytes(2_000_000)),
      Fledge::Entry.file("app/a.bin", Random.new(1).bytes(70_000)),
      Fledge::Entry.directory("app/empty"),
      Fledge::Entry.file(".hidden/file", "hidden"),
    ].each { |entry| entry.write_into(app) }
    date(app)
  end

  # Gives everything in +folder+ the time WRITTEN.
  private def date(folder)
    Dir.glob(File.join(folder, "**", "*"), File::FNM_DOTMATCH).each { |path| File.utime(WRITTEN, WRITTEN, path) }
  end

  private def identity
    association = Fledge::Config::FileAssociation.new(name: "Report", role: "editor", extensions: ["report"], mime_types: [], content_types: [], folders: true,
      defines_type: true)
    Fledge::Identity.new(name: NAME, kind: "windowed", identifier: "com.example.SetupProgram", version: "1.2.3", build: nil, publisher: "Example, Inc.",
      copyright: "© 2026 Example, Inc.", icon:, description: nil, long_description: nil, homepage: "https://example.com", file_associations: [association],
      github_owner: nil, license: nil, links: nil)
  end

  private def icon
    Fledge::Icon.new(base: File.join(ROOT, "test", "fixtures", "windowed_app", "icons", "icon"), name: "icons/icon")
  end

  # Unpacks with rubyzip, since Linux's tar reads no zip file.
  private def unzip(archive, folder)
    require "zip"
    Zip::File.open(archive) do |zip|
      zip.select(&:file?).each do |entry|
        FileUtils.mkdir_p(File.dirname(File.join(folder, entry.name)))
        entry.extract(destination_directory: folder)
      end
    end
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    case ARGV
    in ["fetch", folder, runtimes] then SetupProgram.new.fetch(folder, runtimes)
    in ["write", folder, out] then SetupProgram.new.write(folder, out)
    in ["compare", expected, first, *rest] then SetupProgram.compare(expected, first, *rest)
    else abort "usage: ruby tasks/setup_program.rb fetch FOLDER RUNTIMES, write FOLDER OUT, or compare EXPECTED OUT..."
    end
  rescue Fledge::Error, SetupProgram::Mismatch => e
    abort "#{'::error::' if ENV['GITHUB_ACTIONS']}#{e.message}"
  end
end
