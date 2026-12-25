# frozen_string_literal: true

require "open3"
require_relative "../command"
require_relative "../entry"
require_relative "../error"
require_relative "../ignored_files"

module Fledge
  class Disk
    class FromGit < Disk # :nodoc:
      INSTALL = "An app built for macOS, iOS, or Linux on Windows takes each file's executable bit and each link from git. " \
        "Install git (https://git-scm.com)."

      LIST = %w[ls-files -s -z --recurse-submodules].freeze

      EXECUTABLE = "100755"

      LINK = "120000"

      def initialize
        super
        @indexes = {} # : Hash[String, Hash[String, String]]
      end

      def keeps_links?
        false
      end

      def recorded(folder, entries)
        modes = index(folder)
        entries.map do |entry|
          case entry.type
          when :file then as_recorded(entry, modes[entry.path.b])
          when :symlink then entry.with(link: entry.link.tr("\\", "/"))
          else entry
          end
        end
      end

      private def as_recorded(entry, mode)
        return Entry.symlink(entry.path, entry.content.dup.force_encoding(Encoding::UTF_8)) if mode == LINK

        entry.with(mode: (mode == EXECUTABLE) ? 0o755 : 0o644)
      end

      private def index(folder)
        @indexes[folder] ||= listing(folder).split("\0").to_h do |line|
          staged, path = line.split("\t", 2)
          [path.to_s, staged.to_s[0, 6].to_s]
        end
      end

      private def listing(folder)
        output, said, status = Open3.capture3(IgnoredFiles::ENVIRONMENT, "git", *IgnoredFiles::OPTIONS, *LIST, chdir: folder, binmode: true)
        return output if status.success?

        said = said.force_encoding(Encoding::UTF_8).scrub.strip
        return "" if said.match?(/^fatal: not a git repository/)

        raise Error, "git could not say which files of #{folder} are executable or links:\n#{said}"
      rescue SystemCallError => e
        return "" unless repository?(folder)

        raise Command.missing(["git"], e, install: INSTALL)
      end

      # A folder in no repository has no file git records, so a computer
      # without git builds it.
      private def repository?(folder)
        Pathname(folder).expand_path.ascend.any? { |above| File.exist?(above.join(".git")) }
      end
    end
  end
end
