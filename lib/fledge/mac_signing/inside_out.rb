# frozen_string_literal: true

require_relative "../property_list"

module Fledge
  class MacSigning
    module InsideOut # :nodoc:
      # The program of an app and of the other bundles that are laid out as one.
      APP = %r{\A(?<bundle>.+)/Contents/MacOS/(?<name>[^/]+)\z}

      # A framework's library, whose signature seals its version's folder.
      FRAMEWORK = %r{\A(?<bundle>.+/(?<name>[^/]+)\.framework/Versions/[^/]+)/\k<name>\z}

      # codesign signs a whole bundle when it is given the bundle's program, and
      # seals the files in it as they are then.
      def self.sort(files)
        places = files.to_h { |path| [path, APP.match(path) || FRAMEWORK.match(path)] }.compact # : Hash[String, MatchData]
        [files - places.keys, places.sort_by { |path, place| [-place[:bundle].to_s.count("/"), main?(place) ? 1 : 0, path] }.map(&:first)]
      end

      # A bundle can have other programs beside its own, which it seals too.
      private_class_method def self.main?(place)
        place[:name] == main(place[:bundle].to_s)
      end

      # A bundle whose list can't be read, such as a binary one, most likely has
      # a program of its own name.
      private_class_method def self.main(bundle)
        list = File.join(bundle, "Contents", "Info.plist")
        name = PropertyList.read(File.binread(list))["CFBundleExecutable"] if File.file?(list)
        name || named(bundle)
      rescue PropertyList::Unreadable
        named(bundle)
      end

      private_class_method def self.named(bundle)
        File.basename(bundle, ".*")
      end
    end
  end
end
