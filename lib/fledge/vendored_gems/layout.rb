# frozen_string_literal: true

require_relative "../entry"
require_relative "../error"
require_relative "../mobile_extensions/targets"

module Fledge
  class VendoredGems
    # What a file of <tt>vendor/fledge</tt> holds for a platform: the names
    # of its lists of entries, the entries that each may have, and a phone's
    # libraries.
    #
    # Such a file is input, which a project's review shows only as binary. So
    # a file with anything that a build here doesn't write is refused whole,
    # before anything of it is written: names that would become folders, a
    # link in a library's place, or two entries of which the second would be
    # written through the first.
    class Layout # :nodoc:
      # The kinds of library a phone's build has.
      LIBRARIES = %w[libraries ffi_libraries foreign_libraries].freeze

      # The list of the one folder that RubyGems keeps a desktop gem's
      # extensions in.
      FOLDER = "extension folder"

      # The lists of a desktop's build.
      DESKTOP = [FOLDER, "built", "extensions"].freeze

      # The modes of what a build leaves (Fledge::Entry.walk).
      MODES = { file: [0o644, 0o755], symlink: [0o777], directory: [0o755] }.freeze

      # A library's path among the entries: its number, and its file.
      NUMBERED = %r{\A\d+/[^/]+\z}

      # Raises Fledge::Error unless +libraries+ and +entries+, as Record has
      # them, are what a build for the platform named +platform+ leaves.
      def self.check(platform, libraries, entries)
        sound = (platform == "ios") ? phone?(libraries, entries) : desktop?(libraries, entries)
        raise Error, "not what a build leaves" unless sound && entries.values.all? { |held| apart?(held) && held.all? { |entry| MODES.fetch(entry.type).include?(entry.mode) } }
      end

      private_class_method def self.desktop?(libraries, entries)
        folder, built = entries.values_at(FOLDER, "built").map { |held| held.to_a.map(&:type) }
        libraries.empty? && entries.keys.sort == DESKTOP.sort && folder == [:directory] && !built.to_a.include?(:directory)
      end

      private_class_method def self.phone?(libraries, entries)
        slices = MobileExtensions::Targets::IOS_SLICES
        lists = slices.flat_map { |slice| [*LIBRARIES, "left"].map { |kind| "#{slice}/#{kind}" } }
        libraries.keys.sort == slices.sort && entries.keys.sort == lists.sort && slices.all? do |slice|
          libraries.fetch(slice).keys.sort == LIBRARIES.sort && entries.fetch("#{slice}/left").none? { |entry| entry.type == :directory } &&
            LIBRARIES.all? { |kind| libraries?(libraries.fetch(slice).fetch(kind), entries.fetch("#{slice}/#{kind}")) }
        end
      end

      # Whether +held+ is a file for each library that +said+ describes, whose
      # paths the app can have.
      private_class_method def self.libraries?(said, held)
        said.size == held.size && held.all? { |entry| entry.type == :file && entry.path.match?(NUMBERED) } && said.all? do |library|
          library.fetch("name").is_a?(String) && library.fetch("links").all? { |path| Entry.safe_path?(path) && !path.match?(/[\t\r\n]/) }
        end
      end

      # Whether each of +held+ has a path of its own, with only folders of the
      # others on the way there.
      private_class_method def self.apart?(held)
        types = held.to_h { |entry| [entry.path, entry.type] }
        types.size == held.size && types.keys.all? do |path|
          names = path.split("/")
          (1...(names.size)).all? { |count| types.fetch(names.first(count).join("/"), :directory) == :directory }
        end
      end
    end
  end
end
