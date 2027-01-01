# frozen_string_literal: true

require_relative "../property_list"

module Fledge
  class MacSigning
    module InsideOut # :nodoc:
      # codesign signs a whole bundle when it is given the bundle's program, and
      # seals the files in it as they are then.
      def self.sort(files)
        places = files.to_h { |path| [path, Place.of(path)] }.compact # : Hash[String, Place]
        [files - places.keys, places.sort_by { |path, place| [-place.depth, place.main? ? 1 : 0, path] }.map(&:first)]
      end
    end

    # Where in a bundle a file of code is that could be the bundle's program.
    class Place < Data.define(:bundle, :name) # :nodoc:
      # The program of an app and of the other bundles that are laid out as one.
      APP = %r{\A(?<bundle>.+)/Contents/MacOS/(?<name>[^/]+)\z}

      # A framework's library, whose signature seals its version's folder.
      FRAMEWORK = %r{\A(?<bundle>.+/(?<name>[^/]+)\.framework/Versions/[^/]+)/\k<name>\z}

      # Where a bundle with no Contents folder has its list: one laid out as iOS
      # has it, and a framework. Its program is at its top.
      LISTS = %w[Info.plist Resources/Info.plist].freeze

      def self.of(path)
        found = APP.match(path) || FRAMEWORK.match(path)
        return new(bundle: found[:bundle].to_s, name: found[:name].to_s) if found

        folder = File.dirname(path)
        new(bundle: folder, name: File.basename(path)) if LISTS.any? { |list| File.file?(File.join(folder, list)) }
      end

      def depth
        bundle.count("/")
      end

      # A bundle can have other programs beside its own, which it seals too.
      def main?
        name == (listed || named)
      end

      # Nothing for a list that can't be read, such as a binary one.
      private def listed
        path = ["Contents/Info.plist", *LISTS].map { |list| File.join(bundle, list) }.find { |list| File.file?(list) }
        PropertyList.read(File.binread(path))["CFBundleExecutable"] if path
      rescue PropertyList::Unreadable
        nil
      end

      # A bundle most likely has a program of its own name.
      private def named
        bundle[%r{([^/]+)\.framework/Versions/[^/]+\z}, 1] || File.basename(bundle, ".*")
      end
    end
  end
end
