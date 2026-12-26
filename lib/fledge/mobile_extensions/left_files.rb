# frozen_string_literal: true

require_relative "../binary"
require_relative "../native_build/built_files"

module Fledge
  class MobileExtensions
    # What a phone app carries of the files a gem's builds left in the
    # gem's folder, one build for each of the phone's targets.
    #
    # Under <tt>bundle exec</tt> a gem's Ruby may read, by its path, any
    # file its build left, since RubyGems leaves the gem's folder as the
    # build left it (Fledge::NativeBuild::BuiltFiles), and a desktop's
    # app carries all of it. A phone builds the gem once for each target,
    # into a folder of its own, and the app has one Ruby tree for every
    # target. So the app carries each file every target's build left
    # alike, byte for byte, at its path, as data an <tt>extconf.rb</tt>
    # writes is (#common); and each that the builds left differently, or
    # that only some left, apart for the target whose build left it
    # (#apart), since a file one target's build wrote is not that file
    # for another. A file a build writes for its own use, such as a
    # Makefile, is in neither, as on a desktop
    # (NativeBuild::BuiltFiles::OWN_USE), and neither is what Cargo built
    # for this computer (NativeBuild::CargoHost). Nor does it carry compiled code,
    # which a phone runs only from the app's executable, its frameworks, or its native
    # libraries, where Fledge puts what Ruby loads of it, or the files
    # Fledge's own build writes beside an extension.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   builds = %w[ios-arm64 ios-arm64-simulator].map { |name| Fledge::MobileExtensions::LeftFiles.of(package, File.join(work, name, "adder-1.0.0")) }
    #   Fledge::MobileExtensions::LeftFiles.common(builds).map(&:path) # => ["data/table.txt"]
    #--
    # SPDX-SnippetEnd
    #++
    module LeftFiles
      # The files Fledge's own build of an extension writes in its folder:
      # the shim's report (ExtconfBuild).
      FLEDGES = ["fledge-report.json"].freeze

      # The formats of compiled code (Fledge::Binary.format_of): objects,
      # libraries, and programs, and the static archives that hold them.
      COMPILED = %i[elf macho archive].freeze

      # The entries of what one target's build of +package+ left in
      # +root+, the folder it built in, with paths relative to it
      # (Fledge::NativeBuild::BuiltFiles.of), less what never ships.
      def self.of(package, root)
        shipping(NativeBuild::BuiltFiles.of(package, root, cross: true))
      end

      # +entries+ less what a build writes for its own use, compiled code,
      # and FLEDGES.
      def self.shipping(entries)
        NativeBuild::BuiltFiles.shipping(entries, cross: true).reject do |entry|
          FLEDGES.include?(File.basename(entry.path)) || COMPILED.include?(Binary.format_of(entry.content))
        end
      end

      # The entries in every one of +builds+, each target's #of, alike.
      def self.common(builds)
        first, *rest = builds
        sets = rest.map(&:to_set)
        (first || []).select { |entry| sets.all? { |set| set.include?(entry) } }
      end

      # The entries of each of +builds+, each target's #of by the
      # target's name, that are not in every one alike (#common): what
      # each target's build left for itself, such as data an
      # <tt>extconf.rb</tt> writes for its target.
      def self.apart(builds)
        common = common(builds.values).to_set
        builds.transform_values { |entries| entries.reject { |entry| common.include?(entry) } }
      end
    end
  end
end
