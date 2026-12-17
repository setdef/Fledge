# frozen_string_literal: true

class PinWatch
  # The files of a GitHub release that a pin downloads as the release's
  # assets, each by a name with the pin's version in it, as the pin of
  # LLVM's Windows archive does. A release that lacks one of them is a
  # release whose build has not finished or made nothing for the platform,
  # and a move of the pin to it would find no file to download, so the
  # watch withholds it (PinWatch#find).
  #
  #   AssetNames.lacking(["tool-1.0.0.zip"], "1.0.0", "1.0.1", ["tool-1.0.1.tar.gz"])   # => ["tool-1.0.1.zip"]
  module AssetNames
    # The names of the files that the pins +pins+ (dotted paths) of
    # +sources+, the mapping runtime/sources.yml holds, download from
    # the releases of the GitHub repository +repository+.
    def self.held(sources, pins, repository)
      prefix = "https://github.com/#{repository}/releases/download/"
      pins.flat_map { |pin| urls(sources.dig(*pin.split("."))) }.select { |url| url.start_with?(prefix) }.map { |url| File.basename(url) }.uniq
    end

    # The names in +held+, which hold the version +current+, as they read
    # at +version+, when +assets+, the names of the release's files, lacks
    # them.
    def self.lacking(held, current, version, assets)
      held.map { |name| name.gsub(current, version) }.reject { |name| assets.include?(name) }
    end

    # Every URL of +node+, a pin's mapping, at any depth.
    def self.urls(node)
      return [] unless node.is_a?(Hash)

      (node["url"] ? [node["url"]] : []) + node.values.flat_map { |value| urls(value) }
    end
  end
end
