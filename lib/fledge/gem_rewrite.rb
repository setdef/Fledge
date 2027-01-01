# frozen_string_literal: true

require "digest"
require "yaml"
require_relative "gem_rewrite/gzip"
require_relative "gem_rewrite/tar"

module Fledge
  class GemRewrite # :nodoc:
    DATA = "data.tar.gz"
    CHECKSUMS = "checksums.yaml.gz"

    # What ends the name of a member that is a signature of another.
    SIGNATURE = ".sig"

    def initialize(path)
      @path = path
      @tar = Tar.new(File.binread(path))
    end

    def signed?
      !signatures.empty?
    end

    def write(changed, added: {})
      data = member(DATA) { |tar| Tar.new(tar).with(changed, added:) }
      sums = member(CHECKSUMS) { |text| checksums(text, data.fetch(DATA)) }
      File.binwrite(@path, @tar.with(data.merge(sums), without: signatures))
    end

    private def signatures
      members.keys.select { |name| name.end_with?(SIGNATURE) }
    end

    private def members
      @members ||= @tar.files
    end

    # The member +name+ with the text that the block gives for its own, by its
    # name, or nothing when the file, as an old RubyGems wrote it, lacks it.
    private def member(name)
      members.slice(name).transform_values do |bytes|
        gzip = Gzip.new(bytes)
        gzip.with(yield(gzip.text))
      end
    end

    private def checksums(text, data)
      sums = YAML.safe_load(text).to_h { |algorithm, files| [algorithm, files.to_h { |name, sum| [name, (name == DATA) ? Digest(algorithm).hexdigest(data) : sum] }] }
      YAML.dump(sums)
    end
  end
end
