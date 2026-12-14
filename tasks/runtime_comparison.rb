# frozen_string_literal: true

require "digest"
require "fileutils"
require "tmpdir"
require_relative "../lib/fledge/archive"

# Whether a platform's default and opt-in runtimes hold the same files.
#
# Outfit builds two rubies for each platform, and for some of them in a
# given release the two hold the same files. CI builds and audits both
# runtimes every run (ADR 111), and runs the tests and the parity check on
# the opt-in one only when this finds a file that differs, so that a later
# release whose two rubies differ is tested with nobody in the path.
#
#   ruby tasks/runtime_comparison.rb FOLDER PLATFORM
#
# reads the platform's two archives in FOLDER, says on standard output
# whether they differ and where, and writes differs=true or differs=false
# to GITHUB_OUTPUT.
#
# Nothing under +notices/+ counts: the opt-in runtime's notices and SBOM
# are its own. A file counts by its bytes, its being a link and where it
# points, and whether anyone may run it. Two builds of one input differ
# in one way that means nothing, which this knows exactly and no more:
# the order of AvailableLibraries in an XCFramework's Info.plist, and in
# the copies of such an index that an iOS runtime keeps for each extension,
# which Xcode writes in no fixed order.
class RuntimeComparison
  # One file that the two runtimes don't hold alike: its path in the
  # runtime, and what differs about it (+:default+ and +:opt_in+ say which
  # runtime holds it alone, +:content+ says both hold it differently).
  Difference = Data.define(:path, :what) do
    def to_s
      (what == :content) ? "#{path} differs" : "#{path} is only in the #{what.to_s.tr('_', '-')} runtime"
    end
  end

  # The folder of a runtime that holds its notices, which the comparison
  # leaves out.
  NOTICES = "notices"

  # An XCFramework's Info.plist, or a copy of one that a phone's runtime
  # keeps in its fledge.xcframeworks folder, one for each extension.
  INDEX = %r{(?:\.xcframework/Info|\.xcframeworks/[^/]+)\.plist\z}

  # The libraries an XCFramework's index lists, which Xcode writes in any
  # order.
  AVAILABLE_LIBRARIES = %r{(<key>AvailableLibraries</key>\s*<array>\s*)((?:<dict>.*?</dict>\s*)+)(</array>)}m

  # The comparison of +default+ and +opt_in+, the paths of the two runtime
  # archives of one platform.
  def initialize(default:, opt_in:)
    @default = default
    @opt_in = opt_in
  end

  # The files the two runtimes hold differently, sorted by path.
  def differences
    here = fingerprints(@default)
    there = fingerprints(@opt_in)
    (here.keys | there.keys).sort.filter_map do |path|
      next if here[path] == there[path]

      what = if !there.key?(path) then :default elsif !here.key?(path) then :opt_in else :content end
      Difference.new(path:, what:)
    end
  end

  # Whether the two runtimes hold the same files.
  def same?
    differences.empty?
  end

  # +text+, an XCFramework's index, with its libraries in one order.
  def self.canonical_index(text)
    text.sub(AVAILABLE_LIBRARIES) do
      libraries = Regexp.last_match(2).scan(%r{<dict>.*?</dict>}m).sort.join("\n")
      "#{Regexp.last_match(1)}#{libraries}\n#{Regexp.last_match(3)}"
    end
  end

  # What a file's entry in the runtime is, by its path in it: a link by its
  # target, and any other file by whether anyone may run it and by its
  # bytes. A folder has none.
  private def fingerprints(archive)
    Dir.mktmpdir("runtime-comparison") do |folder|
      Fledge::Archive.unpack(archive, into: folder)
      top = File.join(folder, Dir.children(folder).fetch(0))
      Dir.glob("**/*", File::FNM_DOTMATCH, base: top).sort.each_with_object({}) do |path, found|
        full = File.join(top, path)
        next if File.directory?(full) && !File.symlink?(full)
        next if path == NOTICES || path.start_with?("#{NOTICES}/")

        found[path] = fingerprint(full, path)
      end
    end
  end

  private def fingerprint(full, path)
    return "link #{File.readlink(full)}" if File.symlink?(full)

    bytes = File.binread(full)
    bytes = self.class.canonical_index(bytes) if INDEX.match?(path)
    "#{File.executable?(full) ? 'runs' : 'plain'} #{Digest::SHA256.hexdigest(bytes)}"
  end
end

if $PROGRAM_NAME == __FILE__
  folder, platform = ARGV
  abort "usage: ruby tasks/runtime_comparison.rb FOLDER PLATFORM" unless platform

  found = lambda do |pattern|
    names = Dir.glob(File.join(folder, pattern))
    names.size == 1 or abort "#{'::error::' if ENV['GITHUB_ACTIONS']}#{folder} holds #{names.size} files that match #{pattern}, and needs one"
    names.first
  end
  comparison = RuntimeComparison.new(default: found.call("fledge-runtime-*-#{platform}.tar.gz"), opt_in: found.call("fledge-runtime-*-#{platform}-optin.tar.gz"))
  differences = comparison.differences
  if differences.empty?
    puts "#{platform}: the default and opt-in runtimes hold the same files outside notices/"
  else
    puts "#{platform}: the opt-in runtime differs from the default one in #{differences.size} files:"
    differences.first(50).each { |each| puts "  #{each}" }
  end
  File.write(ENV.fetch("GITHUB_OUTPUT"), "differs=#{!differences.empty?}\n", mode: "a") if ENV["GITHUB_OUTPUT"]
end
