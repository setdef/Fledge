# frozen_string_literal: true

require "digest"
require_relative "../entry"
require_relative "../mobile_extensions"

module Fledge
  class VendoredGems
    # The compiled gems a project keeps for its iPhone and iPad app: for
    # each, a MobileExtensions::GemBuild for devices and one for the
    # Simulator.
    class Phone # :nodoc:
      # For a phone that no compiled gem is kept for.
      class None # :nodoc:
        # No compiled gem.
        def records(_packages, build_args:)
          {} # : Hash[locked_gem, Record]
        end

        # No builds of any gem.
        def builds(_packages, build_args:, into:)
          {} # : Hash[locked_gem, Hash[String, MobileExtensions::GemBuild]]
        end

        # Nothing to say of any gem.
        def reason(_gem)
          nil
        end
      end

      # The kinds of library a GemBuild has.
      KINDS = %w[libraries ffi_libraries foreign_libraries].freeze

      # Reads and writes +store+, a VendoredGems.
      def initialize(store)
        @store = store
      end

      # The Record of each of +packages+ whose extensions are kept, by gem,
      # but for gems compiled with two libraries of one name from outside
      # them (MobileExtensions::ForeignLibrary), of which an app has one.
      def records(packages, build_args:)
        records = @store.records(packages, build_args:)
        refuse_clashing(records)
        @store.records(packages, build_args:)
      end

      # Why +gem+ isn't among #records (VendoredGems#reason).
      def reason(gem)
        @store.reason(gem)
      end

      # The GemBuild of each gem of #records for each slice, by the slice's
      # name, with their libraries written into the folder +into+.
      def builds(packages, build_args:, into:)
        records(packages, build_args:).to_h do |gem, record|
          folder = File.join(into, packages.fetch(gem).spec.full_name)
          [gem, record.libraries.to_h { |slice, _| [slice, build(gem, record, slice, File.join(folder, slice))] }]
        end
      end

      # Keeps +builds+, the GemBuild of +gem+ for each slice, by its name.
      def keep(gem, builds, hidden:)
        libraries = builds.transform_values { |build| KINDS.to_h { |kind| [kind, build.public_send(kind).map { |library| said(library) }] } }
        entries = builds.flat_map { |slice, build| entries(slice, build) }.to_h
        @store.keep(gem, libraries:, entries:, hidden:)
      end

      # Passes over the file of each of +records+, by gem, that has a library
      # from outside its gem which another has of the same name with other
      # bytes.
      private def refuse_clashing(records)
        holders = {} # : Hash[String, Hash[locked_gem, String]]
        records.each { |gem, record| foreign(record).each { |name, bytes| (holders[name] ||= {})[gem] = bytes } }
        holders.each do |name, held|
          next if held.values.uniq.size == 1

          held.each_key { |gem| @store.refuse(gem, "was compiled with another #{File.basename(name)} than #{(held.keys - [gem]).join(' and ')} was") }
        end
      end

      # The name of each library from outside its gem that +record+ has, with
      # its slice, and its bytes.
      private def foreign(record)
        record.libraries.flat_map do |slice, held|
          held.fetch("foreign_libraries").zip(record.files("#{slice}/foreign_libraries")).map do |library, entry|
            ["#{slice}/#{library.fetch('name')}", entry&.content.to_s]
          end
        end
      end

      # The GemBuild that +record+ has of +gem+ for +slice+, its libraries
      # written into +folder+.
      private def build(gem, record, slice, folder)
        libraries, ffi_libraries, foreign_libraries = KINDS.map do |kind|
          paths = record.files("#{slice}/#{kind}").map { |entry| entry.write_into(File.join(folder, kind)) && File.join(folder, kind, entry.path) }
          record.libraries.fetch(slice).fetch(kind).zip(paths).map { |said, path| [said.fetch("name"), path.to_s, said.fetch("links")] }
        end
        MobileExtensions::GemBuild.new(
          libraries: libraries.to_a.map { |feature, path, links| MobileExtensions::Library.new(gem: gem.name, feature:, path:, flags: [], links:) },
          ffi_libraries: ffi_libraries.to_a.map { |file, path, links| MobileExtensions::FfiLibrary.new(gem: gem.name, file:, path:, links:) },
          foreign_libraries: foreign_libraries.to_a.map { |file, path, links| MobileExtensions::ForeignLibrary.new(gem: gem.name, file:, path:, links:) },
          left: MobileExtensions::LeftFiles.shipping(record.files("#{slice}/left")),
        )
      end

      # What says how the app finds +library+.
      private def said(library)
        { "name" => library.is_a?(MobileExtensions::Library) ? library.feature : library.file, "links" => library.links }
      end

      # The entries of +build+, the GemBuild for +slice+, by what they are.
      # Two libraries may have one file name, so each is in a folder of its
      # number.
      private def entries(slice, build)
        libraries = { "libraries" => build.libraries, "ffi_libraries" => build.ffi_libraries, "foreign_libraries" => build.foreign_libraries }.map do |kind, held|
          files = held.map.with_index do |library, index|
            Entry.file("#{index}/#{File.basename(library.path)}", File.binread(library.path), mode: 0o755)
          end
          ["#{slice}/#{kind}", files] # : [String, Array[Entry]]
        end
        [*libraries, ["#{slice}/left", build.left]]
      end
    end
  end
end
