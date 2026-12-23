# frozen_string_literal: true

class LicenseAudit
  # Something the tree ships: a component from the map, or a gem. One
  # with +optin_only+ belongs to a component that is in the platform's
  # opt-in runtime alone (ADR 111), and a default runtime that holds it
  # fails the audit, whatever its own license. One with +tool_only+, the
  # reason a string, is a tool that only makes an app: a default runtime
  # may hold it though its license is one Outfit rules "opt-in only",
  # since no default app contains it. One with +source_in_runtime+ has
  # its source, and the source of what it is linked into, in the folders
  # that list names, where its license asks for them.
  class Component < Data.define(:id, :name, :version, :license, :kind, :first_party, :download, :notice, :source, :ships,
    :supplier, :files, :binaries, :embedded, :sha256, :fallback, :gem_dir, :optin_only, :tool_only, :source_in_runtime, :own_source, :in_app)
    def self.from_map(entry, expand)
      patterns = -> (key) { Array(entry[key]).map { |pattern| pattern.is_a?(Hash) ? pattern.transform_keys(&:to_s) : pattern } }
      new(id: entry.fetch("id"), name: entry.fetch("name"), version: expand.call(entry.fetch("version").to_s),
        license: entry.fetch("license"), kind: entry.fetch("kind"), first_party: entry.fetch("first_party", false),
        download: entry.fetch("download"), notice: entry["notice"], source: entry["source"], ships: expand.call(entry.fetch("ships")),
        supplier: entry["supplier"], files: patterns.call("files"), binaries: patterns.call("binaries"),
        embedded: Array(entry["embedded"]), sha256: entry.fetch("sha256", {}), fallback: entry.fetch("fallback", false), gem_dir: nil, optin_only: entry.fetch("optin_only", false),
        tool_only: entry["tool_only"], source_in_runtime: Array(entry["source_in_runtime"]), own_source: entry["own_source"], in_app: entry["in_app"])
    end
  end
end
