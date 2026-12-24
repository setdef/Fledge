# frozen_string_literal: true

require "fileutils"

class LicenseAudit
  # One folder of source that a runtime carries in notices/sources/ and its
  # release's source bundle holds: the source itself, its license texts,
  # and BUILD.txt, which says how the runtime's copy was built from it.
  class SourceFolder
    # What a folder of source is written for: a runtime of +platform+, the
    # pins of runtime/sources.yml, the folder downloads are cached in, and
    # the commit of Fledge that builds.
    Build = Data.define(:platform, :pins, :downloads, :commit)

    # The folder of the source pin that the component +entry+ of
    # runtime/licenses.yml names, in +build+. Raises for a pin whose
    # BUILD.txt nothing here writes.
    def self.pinned(entry, build)
      kind = { "appimage-runtime" => AppImageRuntime, "libfuse" => Libfuse, "nsis" => Nsis }.fetch(entry.fetch("source")) do |pin|
        raise "no build instructions for #{pin}"
      end
      kind.new(entry, build)
    end

    # The folder of the component +entry+ of runtime/licenses.yml, in
    # +build+.
    def initialize(entry, build)
      @entry = entry
      @build = build
    end

    # Writes the folder into +parent+.
    def write_into(parent)
      folder = File.join(parent, name)
      FileUtils.mkdir_p(folder)
      add_source(folder)
      File.write(File.join(folder, "BUILD.txt"), instructions)
    end

    private def platform = @build.platform

    private def pins = @build.pins

    private def commit = @build.commit
  end
end
