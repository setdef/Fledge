# frozen_string_literal: true

require "yaml"
require_relative "../../tasks/license_audit"

# The evidence runtime/licenses.yml gives a component: the string the
# license audit looks for in each file the component is compiled into.
# A test that writes such a file writes this string into it, so that the
# test follows the entry when a pin's move rewrites it.
module LicenseEvidence
  SOURCES = File.expand_path("../../runtime/sources.yml", __dir__)

  # The strings of AppImage's runtime that the license audit looks for:
  # each library linked into it, with the version of the pins of
  # squashfuse and zlib.
  def self.appimage_runtime
    pins = YAML.safe_load_file(SOURCES)
    "#{of('appimage-runtime')} #{of('libfuse')} squashfuse #{pins.dig('squashfuse', 'version')} " \
      "libzstd, licensed under the terms of inflate #{pins.dig('appimage-zlib', 'version')} musl libc, licensed under the terms of mimalloc: " \
      "#{of('gcc-runtime-alpine')} fuse: unsupported protocol version: "
  end

  def self.of(id)
    YAML.safe_load_file(LicenseAudit::MAP).fetch("components").find { |entry| entry.fetch("id") == id }
      .fetch("embedded").first.fetch("evidence")
  end
end
