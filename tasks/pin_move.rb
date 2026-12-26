# frozen_string_literal: true

require "fileutils"
require_relative "pin_hold"
require_relative "pin_watch"
require_relative "relock"

# Moves the pins the watch found behind to upstream's newer release.
#
# A pin is a version, the URL of each file, and each file's SHA-256, and
# its version is named again in a few files beside runtime/sources.yml:
# runtime/licenses.yml's entries for what the pin builds, a file a tool
# reads (mise.toml, the Gradle wrapper's properties), and CHANGELOG.md.
# A move rewrites all of them as text, so every comment stays, and takes
# each new SHA-256 from upstream's own record of it: GitHub's digest of a
# release asset, or the .sha256 file beside a download. Only where the
# upstream records none does it download the file and compute it. A
# container image, pinned as REPOSITORY:TAG@sha256:DIGEST, moves its tag
# and takes each new digest from the registry's listing of that tag.
#
# An upstream runtime/upstreams.yml marks with hold is never moved: its
# reason says what a person has to do instead. A move to a newer release
# than the one a reverted move took the pin to clears that hold
# (tasks/pin_hold.rb).
#
#   move = PinMove.load(".", PinWatch::Fetch.new)
#   move.call(finding)   # => {"runtime/sources.yml" => "...", ...}
class PinMove
  # Something about a pin, or about what its upstream answers, that a
  # move cannot take as it is.
  class Error < StandardError; end

  # The keys of a mapping whose URL moves that the move knows how to
  # write: anything else in it, such as the SHA-256 of a file inside the
  # download, it would leave false.
  MOVED = %w[url sha256].freeze

  # What CHANGELOG.md's entry for a breaking move starts with, as Cutter
  # reads it.
  BREAKING = "**Breaking:** "

  # A container image pinned by tag and digest.
  IMAGE = /\A(?<repository>[^\s:@]+):(?<tag>[^\s@]+)@sha256:(?<digest>\h{64})\z/

  # The file that lists each upstream and its hold.
  UPSTREAMS = "runtime/upstreams.yml"

  # What a move wrote.
  attr_reader :texts

  # The move of the checkout at +root+, asking +fetch+ for upstreams'
  # records, with each upstream's entry given its hold, if it has one,
  # as reverted.
  def self.load(root, fetch)
    file = YAML.safe_load_file(File.join(root, UPSTREAMS))
    holds = file["reverted"] || {}
    entries = PinWatch.watched(file.fetch("watched"), Pins.load(root))
    new(root, entries.to_h { |name, entry| [name, entry.merge({ "reverted" => holds[name] }.compact)] }, fetch)
  end

  # +entries+ are the upstreams' entries by name, and +fetch+ answers for
  # their records.
  def initialize(root, entries, fetch)
    @root = root
    @entries = entries
    @fetch = fetch
    @texts = {}
  end

  # Why the upstream named +name+ is moved by a person, or nil.
  def hold(name)
    @entries.fetch(name)["hold"]
  end

  # The names of the upstreams a move may change: those not held.
  def movable
    @entries.keys.reject { |name| hold(name) }
  end

  # Moves the pins of +finding+, a PinWatch::Finding or its report's
  # hash, from its current version to its newer one, in the texts this
  # move holds, and returns the files it changed.
  def call(finding)
    finding = finding.to_h
    name = finding.fetch("name")
    entry = @entries.fetch(name)
    upstream = PinWatch::Upstream.from(name, entry)
    from = finding.fetch("current")
    to = finding.fetch("newer")
    raise Error, "#{name} is held: #{hold(name)}" if hold(name)
    raise Error, "#{name}'s move to #{to} was reverted: #{entry['reverted']}" if entry.dig("reverted", "version").to_s == to

    before = @texts.dup
    changed = {}
    if upstream.debs then debs(upstream, from, to, changed)
    else versions(name, entry, upstream, from, to, changed)
    end
    write(UPSTREAMS, PinHold.render(read(UPSTREAMS), PinHold.listed(read(UPSTREAMS)).except(name)), changed) if entry["reverted"]
    changed
  rescue Error, PinWatch::Error
    @texts = before if before
    raise
  end

  # Moves the pins of +upstream+, named +name+ with +entry+, as the
  # release +to+ names them where +from+ named them.
  private def versions(name, entry, upstream, from, to, changed)
    held = held_files(upstream)
    parts(entry, upstream, from, to).each do |part, named, old, new|
      swaps = move_sources(named, part, old, new, changed)
      licenses(part, named, old, new, swaps, changed)
      part.fetch("also", {}).each { |path, patterns| write(path, also(read(path), path, patterns, swaps, old, new), changed) }
      from, to = old, new
    end
    write("runtime/licenses.yml", linked(read("runtime/licenses.yml"), entry["linked"], to), changed) if entry["linked"]
    source(upstream, changed)
    build_tools(upstream, to, changed)
    breaking = upstream.files&.breaking?(held, held_files(upstream))
    write("CHANGELOG.md", changelog(read("CHANGELOG.md"), title(name), from, to, breaking && upstream.files.breaking.reason), changed) if entry.fetch("ships", true)
  end

  # Moves the pin of the source of the Ruby that the files of +upstream+'s
  # release hold (PinWatch::SourceRevision), if it has one, to the
  # revision their SBOMs name, as GitHub archives it, and to that archive's
  # SHA-256; and moves the Bundler the pin records, the pages that give it,
  # and the one Fledge's Gemfile.lock locks, to the one their SBOMs list.
  # A release whose SBOMs name two revisions, or lack Bundler, or list two
  # versions of it moves nothing.
  private def source(upstream, changed)
    rule = upstream.source or return
    text = read("runtime/sources.yml")
    sources = YAML.safe_load(text)
    raise Error, "runtime/sources.yml's #{rule.pin} records no bundler" unless sources.dig(rule.pin, "bundler")

    bodies = rule.sboms(sources).to_h { |url| [url, @fetch.call(url)] }
    revision = agreed_on("revision of Ruby", bodies) { |body, url| rule.revision(body, url) }
    values = { "bundler" => agreed_on("version of Bundler", bodies) { |body, url| rule.bundler.version(body, url) } }
    if revision != sources.dig(rule.pin, "revision")
      url = rule.archive_url(revision)
      # Quoted, since YAML reads a revision of digits alone as a number.
      values.merge!("revision" => %("#{revision}"), "url" => url, "sha256" => @fetch.sha256(url))
    end
    lines = text.lines
    block(lines, [rule.pin]).each do |index|
      lines[index] = lines[index].sub(/\A(\s*(#{values.keys.join('|')}): )\S+/) { "#{Regexp.last_match(1)}#{values.fetch(Regexp.last_match(2))}" }
    end
    write("runtime/sources.yml", lines.join, changed)
    from = sources.dig(rule.pin, "bundler")
    rule.bundler.pages.each { |path| write(path, rule.bundler.moved(read(path), from, values.fetch("bundler")), changed) }
    lock_bundler(rule.bundler, from, values.fetch("bundler"), changed)
    lock_carried(rule.lockfiles, bodies, changed)
  rescue PinWatch::Error => e
    raise Error, e.message
  end

  # Moves each gem that the app of Fledge or of an example ships, and the
  # release's rubies carry at another version, to that version, with the
  # SHA-256 of its gem file, and the version into the app's Gemfile where
  # it pins one, so that each builds with the release's runtimes. Stops the move
  # when a lockfile lacks a gem that a version it would write needs. Each
  # release's record is asked for once.
  private def lock_carried(lockfiles, bodies, changed)
    carried = lockfiles.carried(bodies)
    releases = {}
    Dir.glob(lockfiles.glob, base: @root).sort.each do |path|
      gemfile = path.delete_suffix(".lock")
      written = lock_app(lockfiles, path, gemfile, carried, releases, changed)
      written.each { |name, version, release| complete(lockfiles, path, "#{name} #{version}", release) }
    end
  end

  # Writes into the lockfile at +path+, and its Gemfile +gemfile+, each
  # gem its app ships at the version +carried+ gives it, and returns the
  # gems written, each with its version and release.
  private def lock_app(lockfiles, path, gemfile, carried, releases, changed)
    shipped = lockfiles.shipped(File.join(@root, gemfile), read(path))
    Relock.locked(read(path)).filter_map do |name, locked|
      version = carried[name]
      next if version.nil? || version == locked || !shipped.include?(name)

      url = lockfiles.gem_url(name, version)
      release = releases[url] ||= lockfiles.release(@fetch.call(url), url)
      write(path, Relock.lockfile(read(path), name, locked, version) { release.sha256 }, changed)
      write(gemfile, Relock.gemfile(read(gemfile), name, locked, version), changed)
      [name, version, release]
    end
  end

  # Raises unless the lockfile at +path+ locks what +release+, the release
  # of +gem+, needs.
  private def complete(lockfiles, path, gem, release)
    lacking = lockfiles.lacking(release, read(path))
    return if lacking.empty?

    raise Error, "#{path} lacks #{lacking.map { |name, needs| "#{name} #{needs}" }.join(' and ')}, which #{gem} needs"
  end

  # Moves the Bundler that +bundled+'s lockfile locks, if it locks the
  # one the pin recorded, +from+, to +to+, with the SHA-256 of its gem
  # file. A move that leaves the Bundler as it is asks for no file.
  private def lock_bundler(bundled, from, to, changed)
    return if from == to

    write(bundled.lockfile, bundled.locked(read(bundled.lockfile), from, to, @fetch.sha256(bundled.gem_url(to))), changed)
  end

  # Moves the pin of the code that built the release +to+ of +upstream+
  # (PinWatch::BuildToolsRevision), if it has one, to the commit the
  # release's workflow calls the builder at, as GitHub archives it, and to
  # that archive's SHA-256. A workflow that names no commit, or two, moves
  # nothing.
  private def build_tools(upstream, to, changed)
    rule = upstream.build_tools or return
    text = read("runtime/sources.yml")
    url = rule.workflow_url(to)
    revision = rule.revision(@fetch.call(url), url)
    return if revision == YAML.safe_load(text).dig(rule.pin, "revision")

    archive = rule.archive_url(revision)
    values = { "revision" => %("#{revision}"), "url" => archive, "sha256" => @fetch.sha256(archive) }
    lines = text.lines
    block(lines, [rule.pin]).each do |index|
      lines[index] = lines[index].sub(/\A(\s*(#{values.keys.join('|')}): )\S+/) { "#{Regexp.last_match(1)}#{values.fetch(Regexp.last_match(2))}" }
    end
    write("runtime/sources.yml", lines.join, changed)
  rescue PinWatch::Error => e
    raise Error, e.message
  end

  # The one value that +what+ has in every SBOM of +bodies+, by url, as the
  # block reads it from a body.
  private def agreed_on(what, bodies)
    found = bodies.to_h { |url, body| [url, yield(body, url)] }
    raise Error, "the release's SBOMs name more than one #{what}: #{found.values.uniq.join(', ')}" unless found.values.uniq.one?

    found.values.first
  rescue PinWatch::Error => e
    raise Error, e.message
  end

  # The names of the files the pins of +upstream+ hold in the
  # runtime/sources.yml this move has, when it names files by release
  # (FileSet); none otherwise.
  private def held_files(upstream)
    return [] unless upstream.files

    upstream.files.held(YAML.safe_load(read("runtime/sources.yml")), upstream.pins)
  end

  # Moves a set of Debian packages, +upstream+'s one pin, from the day
  # +from+ to the day +to+, as one: every package file to the build the
  # archive's indexes name now (PinWatch::DebSet), with the SHA-256 the
  # index records. Nothing of such a set ships, so CHANGELOG.md is left
  # as it is.
  private def debs(upstream, from, to, changed)
    keys = upstream.pins.first.split(".")
    newest = upstream.debs.newest(YAML.safe_load(read("runtime/sources.yml")).dig(*keys)) { |url| @fetch.call(url) }
    moved = newest.values.reduce(:merge).reject { |path, package| path == package.filename }
    text = moved.reduce(rename(read("runtime/sources.yml"), keys, upstream, from, to)) do |result, (path, package)|
      result.gsub(/^(\s+)#{Regexp.escape(path)}: \h{64}$/) { "#{Regexp.last_match(1)}#{package.filename}: #{package.sha256}" }
    end
    write("runtime/sources.yml", snapshot_day(text, keys.first, to), changed)
  end

  # +text+ of runtime/sources.yml with the snapshot the set +name+ keeps
  # its files in (kept-pool, a snapshot.debian.org archive at a day) taken
  # to the end of the day +to+: a snapshot holds no build published after
  # its day, so one left at the day the set was first pinned could not
  # serve the builds a move brings. A set that keeps no such snapshot is
  # left as it is.
  private def snapshot_day(text, name, to)
    text.sub(%r{(^#{Regexp.escape(name)}:\n(?:[ \t]+.*\n)*?[ \t]+kept-pool: \S+/archive/debian/)\d{8}T\d{6}Z}) do
      "#{Regexp.last_match(1)}#{to.delete('-')}T235959Z"
    end
  end

  # The text of +path+ as this move has it.
  def read(path)
    @texts[path] ||= File.read(File.join(@root, path))
  end

  # The words CHANGELOG.md and messages name the upstream +name+ by.
  def title(name)
    Array(@entries.fetch(name)["names"]).first || name
  end

  # The commit message of the move of +finding+, as the pin watch commits
  # it: a subject in Conventional Commits' form; a body that says what
  # moved and why, wrapped at 72; the Pin-moved trailer, which names the
  # upstream and the release, for the hold a revert of the commit calls
  # for (tasks/pin_hold.rb).
  def message(finding)
    finding = finding.to_h
    name, from, to = finding.values_at("name", "current", "newer")
    body = "The pin watch found #{title(name)} behind upstream, at #{from}, and moved it with tasks/pin_move.rb, " \
      "which takes each SHA-256 from upstream's own record of it, and checked each new download against its " \
      "SHA-256. Trunk's next full run of CI proves the move, and the build cop reverts it if that run is red " \
      "because of it, after which the watch holds the pin back from #{to}."
    "chore: move #{title(name)} to #{to}\n\n#{body.gsub(/(.{1,72})(?:\s+|\z)/, "\\1\n")}\n" \
      "#{PinHold::MOVED}: #{name} #{to}\n"
  end

  # Writes every text this move changed into the checkout.
  def save
    @texts.each do |path, text|
      FileUtils.mkdir_p(File.dirname(File.join(@root, path)))
      (text.encoding == Encoding::BINARY) ? File.binwrite(File.join(@root, path), text) : File.write(File.join(@root, path), text)
    end
  end

  private def write(path, text, changed)
    return if text == read(path)

    @texts[path] = text
    changed[path] = text
  end

  # What one move rewrites, each part with its entry, its upstream, and
  # the versions it moves from and to: the version the watch compares,
  # and, for an upstream with release, the release name its URLs carry,
  # which the listing gives for the new version. CHANGELOG.md takes the
  # last.
  private def parts(entry, upstream, from, to)
    parts = [[entry, upstream, from, to]]
    release = entry["release"] or return parts

    named = upstream.with(field: release.fetch("field"), current: nil)
    pattern = Regexp.new(release.fetch("pattern").gsub("{version}", Regexp.escape(to)), Regexp::MULTILINE)
    name = @fetch.call(upstream.url)[pattern, "version"] or raise Error, "#{upstream.url} names no release of #{to}"
    sources = YAML.safe_load(read("runtime/sources.yml"))
    old = PinWatch.new(sources:, upstreams: [named], unwatched: {}).current(named)
    parts << [entry.except("release", "licenses", "also").merge(release.slice("licenses", "also")), named, old, name]
  end

  # Moves each pin of +upstream+ in the file of Pins::FILES that holds
  # it. Returns each old value the move replaced with its new one, for the
  # files beside the pins that record them, which have no mapping to write
  # into.
  private def move_sources(upstream, entry, from, to, changed)
    files = upstream.pins.group_by { |pin| Pins.file_of(@root, pin.split(".").first) }
    files.reduce({}) { |swaps, (path, pins)| swaps.merge(move_file(path, upstream.with(pins:), entry, from, to, changed)) }
  end

  # Moves each pin of +upstream+, all of them in the file +pins+: its
  # version, and each file's URL and SHA-256 in the file's own mapping, so
  # that two files which share a SHA-256 now can each take another.
  # Returns each old value it replaced with its new one, but for sizes,
  # whose digits could be part of any number in another file.
  private def move_file(pins, upstream, entry, from, to, changed)
    text = read(pins)
    sources = YAML.safe_load(text)
    swaps = {}
    upstream.pins.each do |pin|
      path = pin.split(".")
      text = rename(text, path, upstream, from, to)
      node = sources.dig(*path)
      urls(node, path).each do |keys, mapping|
        moves = swap(mapping, entry, upstream, from, to)
        text = place(text, keys, moves)
        swaps.merge!(moves.except("size").values.to_h)
      end
      images(node).each do |reference|
        retagged = retag(reference, from, to)
        text = retagged.reduce(text) { |result, (old, new)| result.gsub(old, new) }
        swaps.merge!(retagged)
      end
    end
    check(text, upstream, to)
    write(pins, text, changed)
    swaps
  end

  # +text+, runtime/sources.yml, with each value of +moves+ (a key of the
  # mapping at +keys+, with its old value and its new one) written on the
  # key's line in that mapping, and nowhere else the text holds the old
  # value.
  private def place(text, keys, moves)
    lines = text.lines
    range = block(lines, keys)
    indent = "  " * keys.size
    moves.each do |key, (old, new)|
      next if old == new

      index = range.find { |each| lines[each].match?(/\A#{indent}#{Regexp.escape(key)}: ["']?#{Regexp.escape(old)}["']?(\s+#.*)?$/) }
      raise Error, "runtime/sources.yml's #{keys.join('.')} has no #{key} that holds #{old}" unless index

      lines[index] = lines[index].sub(old) { new }
    end
    lines.join
  end

  # Every mapping under +node+, at the keys +path+, with a URL, each with
  # the keys it is at.
  private def urls(node, path)
    return [] unless node.is_a?(Hash)

    (node.key?("url") ? [[path, node]] : []) + node.flat_map { |key, value| urls(value, [*path, key]) }
  end

  # Every container image reference under +node+, a string of the form
  # REPOSITORY:TAG@sha256:DIGEST, as a match with those three captures.
  private def images(node)
    return node.values.flat_map { |value| images(value) } if node.is_a?(Hash)

    match = IMAGE.match(node.to_s)
    match ? [match] : []
  end

  # The reference that replaces +reference+: the tag with the version
  # moved where it names the version, and the digest the registry gives
  # that tag now. A tag that names no version, such as debian:trixie-slim,
  # is one the registry moves to a new image under the same name, so the
  # pin's version is the day it was pushed, and its move is the digest
  # alone. An image's digest is the SHA-256 of its manifest, which only
  # the registry holds, so the registry's own record of the tag is asked.
  private def retag(reference, from, to)
    tag = reference[:tag].gsub(from, to)
    moved = "#{reference[:repository]}:#{tag}@#{registry_digest(reference[:repository], tag)}"
    (moved == reference.to_s) ? {} : { reference.to_s => moved }
  end

  # The digest of +repository+'s +tag+, from quay.io's tag API or Docker
  # Hub's, the registries the pins name; another stops the move. A
  # repository named with no host is Docker Hub's, and one with no
  # namespace is an official image, in library/, as Docker reads them.
  private def registry_digest(repository, tag)
    host, path = repository.split("/", 2)
    host, path = "docker.io", repository unless path && host.match?(/[.:]/)
    return quay_digest(path, tag) if host == "quay.io"
    raise Error, "#{repository} is on no registry the move can ask for a digest (quay.io, Docker Hub)" unless host == "docker.io"

    namespace, name = path.include?("/") ? path.split("/", 2) : ["library", path]
    JSON.parse(@fetch.call("https://hub.docker.com/v2/namespaces/#{namespace}/repositories/#{name}/tags/#{tag}")).fetch("digest")
  end

  private def quay_digest(path, tag)
    url = "https://quay.io/api/v1/repository/#{path}/tag/?specificTag=#{tag}&onlyActiveTags=true"
    listed = JSON.parse(@fetch.call(url)).fetch("tags").find { |candidate| candidate.fetch("name") == tag }
    raise Error, "#{url} lists no tag #{tag}" unless listed

    listed.fetch("manifest_digest")
  end

  # What changes in +mapping+ when its URL names the version: each key
  # that holds a URL, a SHA-256, or a path in an archive, with its old
  # value and its new one.
  private def swap(mapping, entry, upstream, from, to)
    url = mapping.fetch("url")
    return {} unless url.include?(from)

    member = entry["member"]
    stray = mapping.keys - MOVED - ["size", upstream.field, "version"] - entry.fetch("keep", []) - (member ? [member, "file_sha256"] : [])
    raise Error, "#{url} stands beside #{stray.join(', ')}, which a move cannot know" unless stray.empty?

    new_url, new_sha256 = moved(url, entry, upstream, from, to)
    moves = { "url" => [url, new_url], "sha256" => [mapping.fetch("sha256"), new_sha256] }
    moves["size"] = [mapping.fetch("size").to_s, asset(new_url, upstream).fetch("size").to_s] if mapping.key?("size")
    return moves unless member

    path = mapping.fetch(member).gsub(from, to)
    moves.merge(member => [mapping.fetch(member), path], "file_sha256" => [mapping.fetch("file_sha256"), @fetch.member_sha256(new_url, path)])
  end

  # The URL that replaces +url+ when the release +from+ moves to +to+, and
  # its SHA-256. A release that names its files by what they hold
  # (FileSet) gives each file's name, and its SHA-256, in its
  # SHA256SUMS; any other keeps the name, with the version moved in it.
  private def moved(url, entry, upstream, from, to)
    unless upstream.files
      new_url = url.gsub(from, to)
      return [new_url, sha256(new_url, entry, upstream)]
    end

    folder = File.join(File.dirname(File.dirname(url)), File.basename(File.dirname(url)).gsub(from, to))
    raise Error, "#{url} stands in no folder that names #{from}" if folder == File.dirname(url)

    listed = sums(folder)
    name = upstream.files.successor(File.basename(url), listed.keys)
    ["#{folder}/#{name}", listed.fetch(name)]
  rescue PinWatch::Error => e
    raise Error, e.message
  end

  # The SHA-256 of each file the SHA256SUMS in the +folder+ of a release
  # lists, read once.
  private def sums(folder)
    @sums ||= {}
    @sums[folder] ||= PinWatch::FileSet.sums(@fetch.call("#{folder}/#{PinWatch::FileSet::SUMS}"), "#{folder}/#{PinWatch::FileSet::SUMS}")
  end

  # The SHA-256 of +url+, from upstream's record where it keeps one.
  private def sha256(url, entry, upstream)
    case entry.fetch("checksum", upstream.github? ? "github" : "download")
    when "github" then digest(url, upstream) || @fetch.sha256(url)
    when "beside" then @fetch.call("#{url}.sha256")[/\A\h{64}\b/] || raise(Error, "#{url}.sha256 holds no SHA-256")
    else @fetch.sha256(url)
    end
  end

  # GitHub's listing escapes an asset's URL (LLVM's clang+llvm as
  # clang%2Bllvm), so URLs are compared as they read unescaped.
  private def digest(url, upstream)
    asset(url, upstream)["digest"]&.delete_prefix("sha256:")
  end

  # What GitHub's listing says of the asset at +url+.
  private def asset(url, upstream)
    found = JSON.parse(@fetch.call(upstream.url)).flat_map { |release| release.fetch("assets") }
      .find { |candidate| URI.decode_uri_component(candidate.fetch("browser_download_url")) == URI.decode_uri_component(url) }
    found or raise Error, "#{upstream.url} lists no asset #{url}"
  end

  # +text+ with the version of the pin at +path+ moved: its line in the
  # pin's own block, so another pin that holds the same version is left,
  # and a comment after the value, as YAML reads one, stays.
  private def rename(text, path, upstream, from, to)
    lines = text.lines
    range = block(lines, path)
    key = Regexp.union(upstream.field, path.last)
    found = false
    range.each do |index|
      lines[index] = lines[index].sub(/\A(\s*(?:#{key}): (["']?))(\S*?)\2(\s+#.*)?$/) do
        head, quote, value, comment = Regexp.last_match.captures
        found = true if value.include?(from)
        "#{head}#{value.sub(from, to)}#{quote}#{comment}"
      end
    end
    raise Error, "runtime/sources.yml's #{path.join('.')} has no #{upstream.field} that names #{from}" unless found

    lines.join
  end

  # The lines of +path+'s block: from its key to the next line, not a
  # comment, indented no deeper than that key.
  private def block(lines, path)
    from = 0
    to = lines.size
    path.each_with_index do |key, depth|
      indent = "  " * depth
      start = (from...to).find { |index| lines[index].start_with?("#{indent}#{key}:") }
      raise Error, "runtime/sources.yml has no #{path.join('.')}" unless start

      stop = ((start + 1)...to).find { |index| lines[index] !~ /\A\s*(?:#|$)/ && lines[index][/\A */].size <= indent.size }
      from = start
      to = stop || to
    end
    from...to
  end

  # Raises unless the pins of +upstream+ in +text+ hold +to+.
  private def check(text, upstream, to)
    watch = PinWatch.new(sources: YAML.safe_load(text), upstreams: [upstream], unwatched: {})
    moved = watch.current(upstream)
    raise Error, "the move left #{upstream.pins.join(', ')} at #{moved}, not #{to}" unless moved == to
  rescue PinWatch::Error => e
    raise Error, e.message
  end

  # Moves the entries of runtime/licenses.yml that +entry+ names
  # (licenses) from the release +upstream+'s pin held at +from+ to the
  # one at +to+, with each URL and SHA-256 of +swaps+. An Alpine package's
  # rebuild moves no entry, since the code is the same.
  private def licenses(entry, upstream, from, to, swaps, changed)
    old = upstream.released(from)
    new = upstream.released(to)
    return if old == new || !entry["licenses"]

    entry.fetch("licenses").each { |id| write("runtime/licenses.yml", license(read("runtime/licenses.yml"), id, old, new, swaps), changed) }
  end

  # +text+, runtime/licenses.yml, with the version moved in the entry
  # +id+, which is the only entry of that id (the license audit refuses
  # two): its version, its download, and the evidence its files hold,
  # and each SHA-256 of +swaps+ it records, as of a file the pin is.
  private def license(text, id, from, to, swaps = {})
    entries = text.split(/(?=^  - id: )/)
    moved = entries.map do |entry|
      next entry unless entry.start_with?("  - id: #{id}\n") && entry.include?(from)

      swaps.reduce(entry.gsub(from, to)) { |result, (old, new)| result.gsub(old, new) }
    end
    raise Error, "runtime/licenses.yml has no entry #{id} that names #{from}" if moved == entries

    moved.join
  end

  # +text+, runtime/licenses.yml, with each entry +linked+ names moved to
  # the version of the library its pattern finds in the upstream's build
  # script at +to+.
  private def linked(text, linked, to)
    script = @fetch.call(linked.fetch("url").gsub("{version}", to))
    entries = YAML.safe_load(text).fetch("components")
    linked.except("url").reduce(text) do |result, (id, pattern)|
      found = script[Regexp.new(pattern), "version"] or raise Error, "#{linked.fetch('url')} names no version #{pattern} finds, at #{to}"
      old = entries.find { |entry| entry.fetch("id") == id }&.fetch("version")&.to_s or raise Error, "runtime/licenses.yml has no entry #{id}"
      (old == found) ? result : license(result, id, old, found)
    end
  end

  # +text+ of +path+ with each URL and SHA-256 the move replaced, and the
  # version each of +patterns+ captures.
  private def also(text, path, patterns, swaps, from, to)
    text = swaps.reduce(text) { |result, (old, new)| result.gsub(old, new) }
    patterns.reduce(text) do |result, pattern|
      raise Error, "#{path} has nothing #{pattern} matches with #{from}" unless result.match(Regexp.new(pattern))&.[](:version) == from

      result.sub(Regexp.new(pattern)) { |match| match.sub(from, to) }
    end
  end

  # +text+, CHANGELOG.md, with the move under the unreleased changes:
  # a line already there for +title+ keeps the version it moved from,
  # since the next release's readers never had the one between, and what
  # follows that version, since a person may have written there what the
  # release asks of its readers. A move that breaks Fledge's users
  # (runtime/upstreams.yml's breaking) says so with +breaking+, its
  # reason, and a line that said so stays breaking.
  private def changelog(text, title, from, to, breaking = nil)
    head = text.index("## [Unreleased]\n") or raise Error, "CHANGELOG.md has no [Unreleased] section"
    stop = text.index(/^## \[/, head + 1) || text.size
    section = text[head...stop]
    line = /^- (?<mark>#{Regexp.escape(BREAKING)})?#{Regexp.escape(title)} \S+, from (?<from>\S+)\.(?<rest>(?: .*)?)\n/
    section = if (earlier = line.match(section))
      section.sub(line) { entry(title, earlier[:from], to, breaking, marked: earlier[:mark], rest: earlier[:rest]) }
    elsif section.include?("### Changed\n\n") then section.sub(/^### Changed\n\n(?:- .*\n)*/) { |list| list + entry(title, from, to, breaking) }
    else
      at = section.index(/^### (?:Deprecated|Removed|Fixed|Security)\n/) || section.size
      section.dup.insert(at, "### Changed\n\n#{entry(title, from, to, breaking)}\n")
    end
    text[0...head] + section + text[stop..].to_s
  end

  # The entry for a move of +title+, with +rest+, what already follows the
  # version it moved from. It is marked as breaking when it was, +marked+,
  # or when +breaking+, the reason this move breaks, is given, which goes
  # before +rest+ unless +rest+ gives it.
  private def entry(title, from, to, breaking, marked: nil, rest: "")
    rest = " #{breaking}#{rest}" if breaking && !rest.include?(breaking)
    "- #{BREAKING if marked || breaking}#{title} #{to}, from #{from}.#{rest}\n"
  end
end

# ruby tasks/pin_move.rb REPORT NAME [--message FILE]
# moves the pin NAME that the watch's REPORT found behind, says so, and
# writes the files it changed into the checkout; with --message, writes
# the move's commit message into FILE. It exits 1, saying why, when the
# pin could not be moved, and changes nothing then. A pin held for a person
# or held back by a reverted move is not in the report as behind.
if $PROGRAM_NAME == __FILE__
  args = ARGV.dup
  message = (index = args.index("--message")) && args.slice!(index, 2).last
  report, name = args
  finding = JSON.parse(File.read(report)).find { |each| each["name"] == name && each["status"] == "newer" } or
    abort "#{report} does not find #{name} behind"
  moving = "#{name} #{finding['current']} -> #{finding['newer']}"
  move = PinMove.load(File.expand_path("..", __dir__), PinWatch::Fetch.new(token: ENV.fetch("GITHUB_TOKEN", nil)))
  begin
    changed = move.call(finding)
  rescue PinMove::Error, PinWatch::Error => e
    abort "failed   #{moving}: #{e.message}"
  end
  move.save
  puts "moved    #{moving}: #{changed.keys.join(', ')}"
  File.write(message, move.message(finding)) if message
end
