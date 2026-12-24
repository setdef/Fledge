# frozen_string_literal: true

require_relative "outfit_ruby"

class LicenseAudit
  # The BUILD.txt of one folder of source, and the paths it gives the
  # person who follows it, each of which must lead to a file.
  class BuildFile
    NAME = "BUILD.txt"
    # A path from the BUILD.txt's folder to another.
    ELSEWHERE = %r{(?<![\w./])(?:\.\./)+[\w./+-]*}
    # A path Outfit writes from the folder of its ruby into the notices
    # it keeps there.
    OUTFITS = %r{(?<![\w./])notices/[\w./+-]*}

    # The BUILD.txt Fledge wrote in +folder+, whose paths are those that
    # lead to another folder, and +named+, those in this one.
    def self.fledges(folder, named)
      new(folder) { |text| named + text.scan(ELSEWHERE) }
    end

    # The BUILD.txt Outfit's ruby brought in +folder+, whose paths into
    # the ruby's notices/ are, in a runtime or a bundle of one, paths in
    # the folder +notices+ (OutfitRuby.app_path).
    def self.outfits(folder, notices:)
      new(folder) do |text|
        text.scan(OUTFITS).map { |path| File.join(notices, OutfitRuby.app_path(path).delete_prefix("notices/")) }
      end
    end

    def initialize(folder, &paths)
      @folder = folder
      @paths = paths
    end

    # A line for each path that leads to no file.
    def dangling
      file = File.join(@folder, NAME)
      return [] unless File.file?(file)

      written = @paths.call(File.read(file)).map { |path| path.sub(/[.,]+\z/, "") }
      written.uniq.reject { |path| leads?(File.expand_path(path, @folder)) }.map { |path| "#{file} names #{path}, which leads to no file" }
    end

    private def leads?(path)
      File.file?(path) || Dir.glob("**/*", base: path).any? { |name| File.file?(File.join(path, name)) }
    end
  end
end
