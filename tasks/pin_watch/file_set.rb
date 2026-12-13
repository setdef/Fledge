# frozen_string_literal: true

class PinWatch
  # The files a release of an upstream such as Outfit's builds-dev
  # publishes, which a pin takes whole: a file for each platform, each
  # named for the Ruby it holds, with the SHA-256 of every file in the
  # release's SHA256SUMS (files and breaking in runtime/upstreams.yml).
  #
  # A file's name changes with what it holds, so a move can't write the
  # new name by replacing the old release's version in the old name. The
  # pattern in files splits a name into the capture role, what the file is
  # (x86_64_linux.tar.gz), and the rest, which the release chooses
  # (ruby-4.1.0-dev.). A move gives each file of the pin the file of the
  # new release that has its role, and the SHA-256 SHA256SUMS lists for it.
  #
  # A release that lacks the role of a file the pin holds is a release some
  # platform didn't build, and a pin moved to it would lose that platform's
  # runtime, so the watch takes no such release (PinWatch#find).
  #
  #   files = PinWatch::FileSet.from(entry)
  #   files.lacking(["ruby-4.1.0-dev.macos.tar.gz"], ["SHA256SUMS"])   # => ["macos.tar.gz"]
  class FileSet < Data.define(:pattern, :breaking)
    # The release asset that lists every other asset's SHA-256.
    SUMS = "SHA256SUMS"

    # What makes a move break Fledge's users, as runtime/upstreams.yml's
    # breaking records it: the pattern's capture +capture+ holds a version
    # of which the first +line+ numbers are a line that apps run on; a move
    # that changes any file's line is breaking, for +reason+.
    Breaking = Data.define(:capture, :line, :reason)

    # The files +entry+, an entry of runtime/upstreams.yml, names; nil for
    # an upstream that has none.
    def self.from(entry)
      return nil unless entry["files"]

      breaking = entry["breaking"]&.then { |rule| Breaking.new(capture: rule.fetch("capture"), line: rule.fetch("line"), reason: rule.fetch("reason")) }
      new(pattern: Regexp.new(entry.fetch("files")), breaking:)
    end

    # The names of the files of +node+, a pin's mapping from sources.yml:
    # each URL's last part, at any depth.
    def self.names(node)
      return [] unless node.is_a?(Hash)

      (node["url"] ? [File.basename(node["url"])] : []) + node.values.flat_map { |value| names(value) }
    end

    # The SHA-256 of each file the text +body+ of a SHA256SUMS lists, by
    # name, as sha256sum writes it (a digest, a space, a space or an
    # asterisk, the name); +url+ names the file in an error.
    def self.sums(body, url)
      listed = body.lines(chomp: true).filter_map { |line| line.match(/\A(?<sha256>\h{64}) [ *](?<name>.+)\z/) }
      raise Error, "#{url} lists no file with a SHA-256" if listed.empty?

      listed.to_h { |match| [match[:name], match[:sha256]] }
    end

    # The names of the files that the pins +pins+ (dotted paths) of
    # +sources+, the mapping runtime/sources.yml holds, take from a
    # release: those the pattern reads. A pin of what a release's Ruby was
    # built from (SourceRevision) names a file of another upstream.
    def held(sources, pins)
      pins.flat_map { |pin| FileSet.names(sources.dig(*pin.split("."))) }.uniq.select { |name| pattern.match?(name) }
    end

    # What the file +name+ is, as the pattern's role capture says.
    def role(name)
      pattern.match(name)&.[](:role) or raise Error, "#{name} is no name of a file that #{pattern.source} reads"
    end

    # The roles of the files +held+ names that no file of +assets+ has, and
    # the SHA256SUMS that gives their SHA-256s when no asset is one.
    def lacking(held, assets)
      roles = assets.filter_map { |name| pattern.match(name)&.[](:role) }
      missing = held.map { |name| role(name) }.reject { |each| roles.include?(each) }
      assets.include?(SUMS) ? missing : [*missing, SUMS]
    end

    # The file of +names+ that has the role of the file +name+, which the
    # one release has once.
    def successor(name, names)
      role = role(name)
      found = names.select { |each| pattern.match(each)&.[](:role) == role }
      raise Error, "#{found.size} files of the release have the role #{role}, which #{name} has" unless found.one?

      found.first
    end

    # Whether a move from the files +before+ to the files +after+ (their
    # names) changes the line of Ruby any holds, which breaks Fledge's
    # users when runtime/upstreams.yml's breaking says so.
    def breaking?(before, after)
      !breaking.nil? && lines(before) != lines(after)
    end

    private def lines(names)
      names.filter_map { |name| pattern.match(name)&.[](breaking.capture)&.then { |version| version.scan(/\d+/).first(breaking.line) } }.uniq.sort
    end
  end
end
