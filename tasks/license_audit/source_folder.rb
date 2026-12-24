# frozen_string_literal: true

require "fileutils"
require_relative "build_file"

class LicenseAudit
  # One folder of source that a runtime carries in its notices/ and its
  # release's source bundle holds: the source itself, its license texts,
  # and BUILD.txt, which says how the runtime's copy was built from it.
  # Its #path is the same from notices/ as from the bundle's top folder,
  # so that a path in a BUILD.txt leads to the same file in both.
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
      @named = []
    end

    # Where the folder is, from a runtime's notices/ and from the bundle's
    # top folder.
    def path = "sources/#{name}"

    # The folder's line in the bundle's README.txt.
    def listing = "  #{path}/  #{title} (#{@entry.fetch('license')})"

    # Writes the folder into +notices+, a folder that holds what a
    # runtime's notices/ does, and returns its BuildFile.
    def write_into(notices)
      folder = File.join(notices, path)
      FileUtils.mkdir_p(folder)
      add_source(folder)
      File.write(File.join(folder, BuildFile::NAME), instructions)
      BuildFile.fledges(folder, @named)
    end

    private def title = "#{@entry.fetch('name')} #{@entry.fetch('version')}"

    # Records +path+, one in the folder that the BUILD.txt gives, and
    # returns it.
    private def here(path) = path.tap { @named << path }

    private def platform = @build.platform

    private def pins = @build.pins

    private def commit = @build.commit
  end
end
