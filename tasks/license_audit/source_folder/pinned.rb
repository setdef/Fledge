# frozen_string_literal: true

require "fileutils"
require_relative "../../download_cache"
require_relative "../source_folder"

class LicenseAudit
  class SourceFolder
    # The folder of a source that a pin of runtime/sources.yml names, as its
    # publisher released it.
    class Pinned < SourceFolder
      def name = @entry.fetch("source")

      private def add_source(folder)
        source = pin.fetch("source", pin)
        FileUtils.cp(DownloadCache.new(@build.downloads).fetch(source.fetch("url"), source.fetch("sha256")), folder)
        FileUtils.cp(Dir.glob(File.join(Notices::NOTICES, @entry.fetch("notice"), "*")), folder)
      end

      private def pin = pins.fetch(name)
    end
  end
end
