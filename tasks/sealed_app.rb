# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require_relative "../lib/fledge/archive"
require_relative "../lib/fledge/assembly/record"
require_relative "../lib/fledge/command"
require_relative "../lib/fledge/identity"
require_relative "../lib/fledge/mac_bundle"
require_relative "../lib/fledge/rcodesign"
require_relative "../lib/fledge/runtimes"

# A windowed Mac app that this computer's pinned rcodesign seals, as
# fledge build does on a computer that isn't a Mac, for a Mac to judge: CI
# seals one on each system that runs rcodesign, and its macOS leg verifies
# and opens them all.
#
#   ruby tasks/sealed_app.rb fetch FOLDER          downloads rcodesign
#   ruby tasks/sealed_app.rb seal FOLDER ARCHIVE   seals, with no network
#   ruby tasks/sealed_app.rb verify ARCHIVE...     on a Mac
#
# seal takes rcodesign from FOLDER alone, so the check reaches no server,
# and loads no gem but plist, so that it runs in an Alpine image too.
class SealedApp
  # The arm64 Mac program of the app, whose source is beside it.
  PROGRAM = File.expand_path("../test/fixtures/sealed_app/program", __dir__)

  NAME = "Sealed"

  # How long an app that open has started may take to write its report.
  REPORT_SECONDS = 60

  # Verifies each of +archives+ on this Mac: codesign accepts its bundle,
  # and open starts it. Raises Fledge::Error, which names the archive, when
  # either fails. +wait+ is REPORT_SECONDS.
  def self.verify(*archives, wait: REPORT_SECONDS)
    archives.each do |archive|
      Dir.mktmpdir do |folder|
        Fledge::Archive.unpack(archive, into: folder)
        bundle = File.join(folder, NAME, "#{NAME}.app")
        Fledge::Command.run("codesign", "--verify", "--deep", "--strict", "--verbose=2", bundle, install: Fledge::MacBundle::INSTALL)
        open_app(bundle, File.join(folder, "report"), wait:)
      end
    rescue Fledge::Error => e
      raise Fledge::Error, "#{File.basename(archive)}: #{e.message}"
    end
  end

  # Starts +bundle+ through Launch Services, as Finder does, and waits for
  # the line its program writes to +report+. It waits for the file and not
  # for open -W, which fails when the app ends before open watches it.
  private_class_method def self.open_app(bundle, report, wait:)
    Fledge::Command.run("open", "-n", bundle, "--args", report, install: Fledge::MacBundle::INSTALL)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + wait
    sleep 0.05 until File.size?(report) || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
    raise Fledge::Error, "the app that open started wrote nothing in #{wait} seconds" unless File.size?(report)
  end

  # +computer+ is the Fledge::Platform that seals, and +keeps_links+
  # whether its disk keeps a symbolic link, as fledge build takes it
  # (Fledge::CrossBuild#disk).
  def initialize(computer: Fledge::Platform.local, keeps_links: !computer.windows?, log: $stderr)
    @computer = computer
    @keeps_links = keeps_links
    @log = log
  end

  # Puts this computer's pinned rcodesign in +folder+, under the name its
  # release gives it, as FLEDGE_RUNTIME_DIR holds it.
  def fetch(folder, runtimes: Fledge::Runtimes.new(log: @log), pins: Fledge::Rcodesign::PINS)
    FileUtils.mkdir_p(folder)
    FileUtils.cp(Fledge::Rcodesign.archive(@computer, runtimes:, pins:), folder)
  end

  # Writes to +to+ the archive of the app, sealed by the rcodesign in
  # +folder+.
  def seal(folder, to:, pins: Fledge::Rcodesign::PINS)
    Dir.mktmpdir do |work|
      app = File.join(work, NAME)
      bundle = Fledge::MacBundle.new(identity, folder: app)
      launcher = lay_out(bundle, work)
      rcodesign = Fledge::Rcodesign.fetch(@computer, runtimes: Fledge::Runtimes.new(folder:), work:, pins:)
      record = record(app, bundle)
      bundle.finish(launcher, seal: rcodesign, unwritten: @keeps_links ? {} : record.links(File.join(bundle.path, "Contents")))
      FileUtils.mkdir_p(File.dirname(to))
      Fledge::Archive.pack(app, to:, known: record.to_h)
    end
  end

  private def identity
    Fledge::Identity.new(name: NAME, kind: "windowed", identifier: "com.example.Sealed", version: "1.0", build: nil, publisher: nil,
      copyright: nil, icon: nil, description: nil, long_description: nil, homepage: nil, file_associations: [], github_owner: nil,
      license: nil, links: nil)
  end

  # Writes what the bundle holds before it is finished: a file, a second
  # program, which the seal leaves as it is, and both folders the launcher
  # reads through links in MacOS. Returns the program's copy for the bundle
  # to take.
  private def lay_out(bundle, work)
    resources = bundle.resources
    FileUtils.mkdir_p([File.join(resources, "app"), File.join(resources, "bin")])
    File.write(File.join(resources, "app", "main.rb"), "puts \"sealed\"\n")
    helper = File.join(resources, "bin", "helper")
    launcher = File.join(work, "launcher")
    [helper, launcher].each do |copy|
      FileUtils.cp(PROGRAM, copy)
      File.chmod(0o755, copy)
    end
    launcher
  end

  # What the archive takes from the build rather than the disk: the modes of
  # the programs and the links.
  private def record(app, bundle)
    record = Fledge::Assembly::Record.new(app)
    programs = %W[Contents/MacOS/#{NAME} Contents/Resources/bin/helper]
    record.note(bundle.path, programs.map { |path| Fledge::Entry.file(path, "", mode: 0o755) } + bundle.links)
    record
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    case ARGV
    in ["fetch", folder] then SealedApp.new.fetch(folder)
    in ["seal", folder, archive] then SealedApp.new.seal(folder, to: archive)
    in ["verify", first, *rest] then SealedApp.verify(first, *rest)
    else abort "usage: ruby tasks/sealed_app.rb fetch FOLDER, seal FOLDER ARCHIVE, or verify ARCHIVE..."
    end
  rescue Fledge::Error => e
    abort e.message
  end
end
