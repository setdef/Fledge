# frozen_string_literal: true

require "bundler"
require "json"

class PinWatch
  # The source of the Ruby that a release of an upstream such as Outfit's
  # builds holds, which a second pin of runtime/sources.yml keeps beside
  # the release's files (source in runtime/upstreams.yml). The ruby/spec
  # check takes its specs from that source, so it must be the revision the
  # release built, and a move of the files moves it with them.
  #
  # The release says which revision it built in each file's SBOM, as the
  # version of the package for Ruby, "4.1.0 (30054fe83a)". A release
  # holds one ruby for each platform, and they must name one revision.
  #
  # The source also says which Bundler the release's rubies carry: its
  # lib/bundler/version.rb, which the pin records (bundler), and which the
  # pages that tell a developer to install that Bundler give (Bundled).
  #
  #   source = PinWatch::SourceRevision.from(entry)
  #   source.revision(File.read("ruby-4.1.0.macos.spdx.json")) # => "30054fe83a"
  #   source.archive_url("30054fe83a") # => "https://github.com/ruby/ruby/archive/30054fe83a.tar.gz"
  class SourceRevision < Data.define(:pin, :from, :archive, :package, :named, :bundler, :examples)
    # The source +entry+, an entry of runtime/upstreams.yml, names; nil
    # for an upstream that names none.
    def self.from(entry)
      rule = entry["source"] or return nil

      new(pin: rule.fetch("pin"), from: rule.fetch("from"), archive: rule.fetch("archive"), package: Regexp.new(rule.fetch("package")),
        named: Regexp.new(rule.fetch("named")), bundler: Bundled.from(rule.fetch("bundler")), examples: Examples.from(rule.fetch("examples")))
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

    # The examples' lockfiles, which lock gems the release's rubies carry,
    # bundled or default, so that each app builds with the runtimes it
    # ships with: +package+ finds a gem's name in the name of an SBOM's
    # package, +lockfiles+ is the glob of the lockfiles, and +gem+ the URL
    # of what RubyGems.org's API answers for a release of a gem, with
    # {name} and {version}.
    #
    #   examples = PinWatch::SourceRevision::Examples.from(entry["source"]["examples"])
    #   examples.gem_url("fiddle", "1.1.9") # => "https://rubygems.org/api/v2/rubygems/fiddle/versions/1.1.9.json"
    class Examples < Data.define(:package, :lockfiles, :gem)
      # The rule +rule+, the examples of a source in runtime/upstreams.yml.
      def self.from(rule)
        new(package: Regexp.new(rule.fetch("package")), lockfiles: rule.fetch("lockfiles"), gem: rule.fetch("gem"))
      end

      # The URL of the record of the release +version+ of the gem +name+.
      def gem_url(name, version)
        gem.gsub("{name}", name).gsub("{version}", version)
      end

      # A release of a gem: the SHA-256 of its gem file, and the gems it
      # needs, each with its requirement.
      Release = Data.define(:sha256, :needs)

      # The release that the record +body+, the one at +url+, gives.
      def release(body, url = "a release's record")
        record = JSON.parse(body)
        needs = record.fetch("dependencies").fetch("runtime").to_h { |each| [each.fetch("name"), each.fetch("requirements")] }
        Release.new(sha256: record.fetch("sha"), needs:)
      rescue JSON::ParserError, KeyError => e
        raise Error, "#{url} is no record of a release: #{e.message}"
      end

      # The names of the gems that the app of the Gemfile at +gemfile+
      # ships: its default group's, and those the lockfile +lockfile+ says
      # they need. A gem that only another group asks for is compiled by no
      # build, and stays as its developer chose it.
      def shipped(gemfile, lockfile)
        specs = Bundler::LockfileParser.new(lockfile).specs.group_by(&:name)
        dependencies = Bundler::Dsl.new.tap { |dsl| dsl.eval_gemfile(gemfile) }.dependencies
        wanted = dependencies.select { |dependency| dependency.groups.include?(:default) }.map(&:name)
        found = Set.new
        while (name = wanted.pop)
          next unless found.add?(name)

          specs.fetch(name, []).each { |spec| wanted.concat(spec.dependencies.map(&:name)) }
        end
        found
      end

      # What +release+ needs that the lockfile +lockfile+ locks no release
      # of, each as the gem's name and requirement.
      def lacking(release, lockfile)
        specs = Bundler::LockfileParser.new(lockfile).specs
        release.needs.reject do |name, needs|
          requirement = Gem::Requirement.new(needs.split(", "))
          specs.any? { |spec| spec.name == name && requirement.satisfied_by?(spec.version) }
        end
      end

      # The version of each gem the SBOMs +bodies+, by url, list, by the
      # gem's name, or raises.
      def carried(bodies)
        bodies.reduce({}) do |found, (url, body)|
          found.merge(listed(body, url)) do |name, one, other|
            raise Error, "the release's SBOMs list #{name} at #{one} and at #{other}" unless one == other

            one
          end
        end
      end

      private def listed(body, url)
        JSON.parse(body).fetch("packages").filter_map { |entry| [package.match(entry["name"].to_s)&.[](:name), entry["versionInfo"]] }
          .reject { |name, _| name.nil? }.to_h
      rescue JSON::ParserError, KeyError => e
        raise Error, "#{url} is no SBOM: #{e.message}"
      end
    end

    # The Bundler that the Ruby of the source carries, which each SBOM of
    # the release lists as its package +package+, and the pages that tell
    # a developer to install it: the Bundler that every desktop runtime
    # holds, which the pin of the source records (bundler in
    # runtime/sources.yml). A line of a page gives it when the line
    # names Bundler (Bundler, bundle _4.1.1_, BUNDLED WITH), and then
    # every version on it must be the recorded one, so a page that words
    # the step another way is still held to it. Fledge's own lockfile locks
    # it too, with the SHA-256 of the gem file at +gem+, the URL of a
    # release of Bundler, with {version}.
    #
    #   bundled = PinWatch::SourceRevision::Bundled.from(entry["source"]["bundler"])
    #   bundled.version(File.read("ruby-4.1.0.macos.spdx.json")) # => "4.1.1"
    #   bundled.versions_in("$ gem install bundler -v 4.1.1\n") # => ["4.1.1"]
    class Bundled < Data.define(:package, :pages, :lockfile, :gem)
      # A version: three numbers or more, the last of which may have a
      # suffix, such as 4.1.0.beta2.
      VERSION = /\d+(?:\.[0-9A-Za-z]+){2,}/

      # The lines a page gives Bundler's version on.
      NAMING = /bundler|bundle _\d|BUNDLED WITH/i

      # The rule +rule+, the bundler of a source in runtime/upstreams.yml.
      def self.from(rule)
        new(package: Regexp.new(rule.fetch("package")), pages: rule.fetch("pages"), lockfile: rule.fetch("lockfile"), gem: rule.fetch("gem"))
      end

      # The URL of the gem file of the release +version+ of Bundler.
      def gem_url(version)
        gem.gsub("{version}", version)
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

      # +lockfile+, the text of a Gemfile.lock, with the Bundler +from+
      # that it locks written as +to+, whose gem file has the SHA-256
      # +sha256+: under BUNDLED WITH, and in the CHECKSUMS entry for
      # bundler. A lockfile that locks another Bundler is left as it is.
      def locked(lockfile, from, to, sha256)
        version = Regexp.escape(from)
        lockfile
          .sub(/^(BUNDLED WITH\r?\n\s+)#{version}(?=\r?$)/) { "#{Regexp.last_match(1)}#{to}" }
          .sub(/^(  bundler \()#{version}(\) sha256=)\h{64}/) { "#{Regexp.last_match(1)}#{to}#{Regexp.last_match(2)}#{sha256}" }
      end
    end
  end
end
