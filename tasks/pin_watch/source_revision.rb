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
  #   source = PinWatch::SourceRevision.from(entry)
  #   source.revision(File.read("ruby-4.1.0-dev.macos.spdx.json")) # => "8e92f5f0cb"
  #   source.archive_url("8e92f5f0cb") # => "https://github.com/ruby/ruby/archive/8e92f5f0cb.tar.gz"
  class SourceRevision < Data.define(:pin, :from, :archive, :package, :named)
    # The source +entry+, an entry of runtime/upstreams.yml, names; nil
    # for an upstream that names none.
    def self.from(entry)
      rule = entry["source"] or return nil

      new(pin: rule.fetch("pin"), from: rule.fetch("from"), archive: rule.fetch("archive"), package: Regexp.new(rule.fetch("package")),
        named: Regexp.new(rule.fetch("named")))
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
  end
end
