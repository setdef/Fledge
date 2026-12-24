# frozen_string_literal: true

require "fileutils"
require_relative "../outfit_ruby"
require_relative "../source_folder"

class LicenseAudit
  class SourceFolder
    # A folder of source that the runtime has from Outfit's ruby, for code
    # that is inside a program Fledge adds, copied as it is: its BUILD.txt
    # is Outfit's.
    class Outfit < SourceFolder
      # The folder the runtime folder +runtime+ keeps at +kept+, such as
      # notices/outfit/sources/glibc, which the component +entry+ of
      # runtime/licenses.yml lists.
      def initialize(entry, kept, runtime)
        super(entry, nil)
        @kept = kept
        @runtime = runtime
      end

      def path = @kept.delete_prefix("notices/")

      # Copies the runtime's folder into +notices+, unless it is there
      # already, as in the runtime itself. Raises when the runtime lacks it.
      def write_into(notices)
        from = File.join(@runtime, @kept)
        raise "#{from} is not there, and the source bundle holds it" unless File.directory?(from)

        folder = File.join(notices, path)
        FileUtils.mkdir_p(File.dirname(folder))
        FileUtils.cp_r(from, folder) unless File.exist?(folder)
        BuildFile.outfits(folder, notices:)
      end
    end
  end
end
