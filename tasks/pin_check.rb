# frozen_string_literal: true

require "json"
require "open3"
require "tmpdir"
require "yaml"
require_relative "../lib/fledge/archive"
require_relative "../lib/fledge/binary"
require_relative "../lib/fledge/platform"
require_relative "download_cache"
require_relative "pin_watch"
require_relative "ruby_spec/outfit_set"
require_relative "runtime_builder/glibc_runtime"

# The checks of a pin's move that need no run of CI, made before the
# pin watch commits the move to trunk, where trunk's next full run of CI
# proves the rest.
#
# A move takes each new SHA-256 from upstream's record of it, without
# downloading the file, and rewrites runtime/licenses.yml's entries for
# what the pin builds. So each file whose URL the move put in
# runtime/sources.yml is downloaded, into a folder of its own, and has
# to match its SHA-256, as every build that fetches it will require; and
# each entry of runtime/licenses.yml that runtime/upstreams.yml names for
# the pin (licenses, and release's licenses) has to name the release the
# pin moved to, as the license audit of every runtime built from it will
# require. And no file of a Linux ruby of Outfit's that the move pins may
# need a newer glibc than the floor of the runtime that takes it
# (Fledge::Platform::LINUX_FLOORS), which the runtime's build refuses: a
# release says nowhere in its listing that it raised one, so only its
# files show it. And the ruby/spec check has to read Outfit's set in the
# archive of the builder that the move pins (RubySpec::OutfitSet): the
# builder can change the file the set is read from in any release, which
# the gate, offline, can't see.
#
#   PinCheck.new(before:, after:, entry:, cache: DownloadCache.new(dir)).problems("3.8.1")
#   # => [] when the move passes
class PinCheck
  # The texts of runtime/sources.yml and runtime/licenses.yml before the
  # move and after it, as hashes of path to text; the pin's entry of
  # runtime/upstreams.yml; a cache to download with
  # (DownloadCache#fetch); and the tools that read a Linux ruby's compiled
  # files.
  # The check of the move of the pin whose entry of runtime/upstreams.yml
  # is +entry+, in the checkout at +root+, against its HEAD, which has not
  # committed the move; downloading with +cache+. A file of Pins::FILES
  # that the checkout lacks is read neither at HEAD nor in the checkout,
  # as Pins.load leaves it out.
  def self.of(root, entry, cache:)
    paths = [*Pins.present(root), "runtime/licenses.yml"]
    before = paths.to_h { |path| [path, committed(root, path)] }
    after = (paths + entry.fetch("verified", {}).keys).to_h { |path| [path, File.read(File.join(root, path))] }
    new(before:, after:, entry:, cache:)
  end

  private_class_method def self.committed(root, path)
    text, status = Open3.capture2("git", "show", "HEAD:#{path}", chdir: root)
    raise "git show HEAD:#{path} failed" unless status.success?

    text
  end

  def initialize(before:, after:, entry:, cache:, readers: Fledge::Binary::Readers.local("linux"))
    @before = before
    @after = after
    @entry = entry
    @cache = cache
    @readers = readers
  end

  # What is wrong with the move to +to+, as sentences; none when it
  # passes.
  def problems(to)
    refused = downloads
    refused + (refused.empty? ? floors + outfit_set : []) + licenses(to).compact + verifications(to)
  end

  # Why the ruby/spec check can't read Outfit's set in the builder's
  # archive the move pins; nothing when it can, or when the move leaves
  # that archive as it was. An entry with build_tools moves it.
  private def outfit_set
    return [] unless @entry["build_tools"]

    set = RubySpec::OutfitSet.for(sources: sources(@after))
    return [] unless moved.include?([set.url, set.sha256])

    Dir.mktmpdir("pin-set") do |folder|
      set.failing(set.folder_in(Fledge::Archive.unpack(@cache.fetch(set.url, set.sha256), into: folder)))
    end
    []
  rescue RuntimeError => e
    [e.message]
  end

  # Each component the entry's verified names that a verification
  # metadata file lacks at +to+. Gradle refuses an artifact its file has
  # no entry for, and a file records each system's artifacts, so only a
  # run on each system can seed it (tasks/gradle_dependencies.rb), which
  # a move on the watch's one runner can't.
  private def verifications(to)
    @entry.fetch("verified", {}).flat_map do |path, components|
      text = @after.fetch(path)
      components.reject { |component| text.include?(%(<component group="#{component.split(':').first}" name="#{component.split(':').last}" version="#{to}">)) }
        .map { |component| "#{path} has no entry for #{component} #{to}: seed it on Linux, macOS, and Windows with `ruby tasks/gradle_dependencies.rb seed STORE --write`, and land that before the move" }
    end
  end

  # Each file new to the pins, downloaded and checked.
  private def downloads
    moved.filter_map do |url, sha256|
      @cache.fetch(url, sha256)
      nil
    rescue Fledge::Error => e
      "#{url} is not the file whose SHA-256 the pin records as #{sha256}: #{e.message}"
    end
  end

  # Every URL and SHA-256 that the move put in the pins (Pins::FILES).
  private def moved
    @moved ||= (pinned(sources(@after)) - pinned(sources(@before))).uniq
  end

  private def sources(texts)
    Pins::FILES.filter_map { |path| texts[path] }.map { |text| YAML.safe_load(text) }.reduce({}, :merge)
  end

  # What keeps each Linux ruby of Outfit's that the move pins from its
  # runtime: a file that needs a newer glibc than the runtime's floor, for
  # which the build of the runtime would fail (RuntimeBuilder::GlibcRuntime).
  private def floors
    Fledge::Platform::LINUX_FLOORS.flat_map do |platform, kinds|
      kinds.filter_map do |kind, floor|
        url, sha256 = sources(@after).dig("outfit", "platforms", platform, kind.to_s)&.values_at("url", "sha256")
        past_floor(url, needing_glibc(@cache.fetch(url, sha256)), "#{platform}'s #{kind} runtime", floor.glibc) if moved.include?([url, sha256])
      end
    end
  end

  # Why the ruby at +url+, whose files need the glibc that +needing+ says,
  # can't be in +runtime+, whose floor is +floor+; nil when it can. A tool
  # that reads none of the files, as one that refuses another processor's
  # would, proves nothing.
  private def past_floor(url, needing, runtime, floor)
    return "#{url} has no ELF file that could be read, so nothing shows which glibc it needs" if needing.empty?

    late = RuntimeBuilder::GlibcRuntime.above_floor(needing, floor)
    return if late.empty?

    "#{url} needs a newer glibc than #{floor}, the floor of #{runtime} (Fledge::Platform::LINUX_FLOORS): #{late.join(', ')}. " \
      "A higher floor is a breaking change, which a person makes, with its image in runtime/sources.yml's manylinux pin, before this move"
  end

  # The glibc each file of the ruby in +archive+ needs.
  private def needing_glibc(archive)
    Dir.mktmpdir("pin-floor") do |folder|
      RuntimeBuilder::GlibcRuntime.needing_glibc(Fledge::Archive.unpack(archive, into: folder), readers: @readers)
    end
  end

  private def licenses(to)
    components = YAML.safe_load(@after.fetch("runtime/licenses.yml")).fetch("components").to_h { |component| [component.fetch("id"), component] }
    # The license map names an Alpine package's upstream version, as the
    # move writes it (PinWatch::Upstream#released).
    released = @entry["package"] ? PinWatch::AlpinePackage.upstream(to) : to
    named = @entry.fetch("licenses", []).map { |id| [id, released] }
    if (release = @entry["release"])
      name = YAML.safe_load(@after.fetch("runtime/sources.yml")).dig(*@entry.fetch("pins").first.split("."), release.fetch("field")).to_s
      named += release.fetch("licenses", []).map { |id| [id, name] }
    end
    named.map do |id, version|
      component = components[id] or next "runtime/licenses.yml has no entry #{id}"
      "runtime/licenses.yml's #{id} does not name #{version}" unless component.to_s.include?(version)
    end
  end

  # Every URL and SHA-256 +sources+ pins: those of its mappings; and for a
  # set of Debian packages, each package's file below its platform's
  # archive, which the set names by path alone.
  private def pinned(sources)
    return files(sources) + debs(sources) if @entry["suites"]

    files(sources)
  end

  private def debs(sources)
    set = sources.dig(*@entry.fetch("pins").first.split("."))
    set.fetch("packages").flat_map do |platform, packages|
      packages.map { |path, sha256| ["#{set.fetch('archives').fetch(platform)}/#{path}", sha256] }
    end
  end

  # Every URL and SHA-256 of a mapping under the pins' +node+.
  private def files(node)
    return [] unless node.is_a?(Hash)

    here = (node.key?("url") && node.key?("sha256")) ? [node.values_at("url", "sha256")] : []
    here + node.values.flat_map { |value| files(value) }
  end
end

# ruby tasks/pin_check.rb REPORT NAME
# checks the move of the pin NAME, whose versions the watch's REPORT
# gives, in the checkout against its HEAD, which has not committed the
# move; it says what is wrong and exits 1 when anything is. Each file is
# downloaded into a folder of its own, and never taken from a download
# the move itself made.
if $PROGRAM_NAME == __FILE__
  root = File.expand_path("..", __dir__)
  report, name = ARGV
  finding = JSON.parse(File.read(report)).find { |each| each["name"] == name } or abort "#{report} has no #{name}"
  file = YAML.safe_load_file(File.join(root, "runtime/upstreams.yml"))
  entry = PinWatch.watched(file.fetch("watched"), Pins.load(root)).fetch(name)
  problems = Dir.mktmpdir("pin-check") do |folder|
    PinCheck.of(root, entry, cache: DownloadCache.new(folder)).problems(finding.fetch("newer"))
  end
  problems.each { |problem| warn "#{name}: #{problem}" }
  exit(problems.empty? ? 0 : 1)
end
