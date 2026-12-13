# frozen_string_literal: true

class PinWatch
  # The source of the Ruby that a release of an upstream such as Outfit's
  # builds-dev holds, which a second pin of runtime/sources.yml keeps beside
  # the release's files (source in runtime/upstreams.yml). The ruby/spec
  # check takes its specs from that source, so it must be the revision the
  # release built, and a move of the files moves it with them.
  #
  # The release says which revision it built in each file's SBOM, as the
  # version of the package for Ruby, "4.1.0-dev (8e92f5f0cb)". A release
  # holds one ruby for each platform, and they must name one revision.
  #
  # The source also says which Bundler the release's rubies carry: its
  # lib/bundler/version.rb, which the pin records (bundler), and which the
  # pages that tell a developer to install that Bundler give (Bundled).
  #
  #   source = PinWatch::SourceRevision.from(entry)
  #   source.revision(File.read("ruby-4.1.0-dev.macos.spdx.json")) # => "8e92f5f0cb"
  #   source.archive_url("8e92f5f0cb") # => "https://github.com/ruby/ruby/archive/8e92f5f0cb.tar.gz"
  class SourceRevision < Data.define(:pin, :from, :archive, :package, :named, :bundler)
    # The source +entry+, an entry of runtime/upstreams.yml, names; nil
    # for an upstream that names none.
    def self.from(entry)
      rule = entry["source"] or return nil

      new(pin: rule.fetch("pin"), from: rule.fetch("from"), archive: rule.fetch("archive"), package: Regexp.new(rule.fetch("package")),
        named: Regexp.new(rule.fetch("named")), bundler: Bundled.from(rule.fetch("bundler")))
    end

    # The URLs of the SBOMs of the platforms of the pin +from+ names in
    # +sources+, the mapping runtime/sources.yml holds.
    def sboms(sources)
      sources.fetch(from).fetch("platforms").values.flat_map { |kinds| kinds.values.filter_map { |kind| kind.dig("sbom", "url") } }.uniq
    end

    # The URL of the archive of +revision+'s source.
    def archive_url(revision)
      archive.gsub("{revision}", revision)
    end

    # The revision the SBOM +body+, the one at +url+, names for Ruby, or
    # raises.
    def revision(body, url = "an SBOM")
      packages = JSON.parse(body).fetch("packages")
      found = packages.filter_map { |entry| entry["versionInfo"].to_s[named, "revision"] if package.match?(entry["name"].to_s) }.uniq
      raise Error, "#{url} names #{found.size} revisions of Ruby, not one" unless found.one?

      found.first
    rescue JSON::ParserError, KeyError => e
      raise Error, "#{url} is no SBOM: #{e.message}"
    end

    # The Bundler that the Ruby of the source carries, which each SBOM of
    # the release lists as its package +package+, and the pages that tell
    # a developer to install it: the Bundler that every desktop runtime
    # holds, which the pin of the source records (bundler in
    # runtime/sources.yml). A line of a page gives it when the line
    # names Bundler (Bundler, bundle _4.1.2_, BUNDLED WITH), and then
    # every version on it must be the recorded one, so a page that words
    # the step another way is still held to it.
    #
    #   bundled = PinWatch::SourceRevision::Bundled.from(entry["source"]["bundler"])
    #   bundled.version(File.read("ruby-4.1.0-dev.macos.spdx.json")) # => "4.1.2"
    #   bundled.versions_in("$ gem install bundler -v 4.1.2\n") # => ["4.1.2"]
    class Bundled < Data.define(:package, :pages)
      # A version: three numbers or more, the last of which may have a
      # suffix, such as 4.1.0.beta2.
      VERSION = /\d+(?:\.[0-9A-Za-z]+){2,}/

      # The lines a page gives Bundler's version on.
      NAMING = /bundler|bundle _\d|BUNDLED WITH/i

      # The rule +rule+, the bundler of a source in runtime/upstreams.yml.
      def self.from(rule)
        new(package: Regexp.new(rule.fetch("package")), pages: rule.fetch("pages"))
      end

      # The version of Bundler that the SBOM +body+, the one at +url+,
      # lists, or raises.
      def version(body, url = "an SBOM")
        found = JSON.parse(body).fetch("packages").filter_map { |entry| entry["versionInfo"] if package.match?(entry["name"].to_s) }.uniq
        raise Error, "#{url} lists #{found.size} versions of Bundler, not one" unless found.one?

        found.first
      rescue JSON::ParserError, KeyError => e
        raise Error, "#{url} is no SBOM: #{e.message}"
      end

      # Every version the lines of +page+ that name Bundler give.
      def versions_in(page)
        page.lines.grep(NAMING).flat_map { |line| line.scan(VERSION) }
      end

      # +page+ with the version +from+ written as +to+ on the lines that
      # name Bundler.
      def moved(page, from, to)
        page.lines.map { |line| NAMING.match?(line) ? line.gsub(VERSION) { |found| (found == from) ? to : found } : line }.join
      end
    end
  end
end
