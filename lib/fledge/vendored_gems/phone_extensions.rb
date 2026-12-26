# frozen_string_literal: true

require "digest"
require_relative "../mobile_extensions"

module Fledge
  class VendoredGems
    # Takes a Fledge::MobileExtensions' place in the project of an iPhone and
    # iPad app: it hands out the gems the app's project keeps compiled, and
    # has the rest compiled.
    class PhoneExtensions # :nodoc:
      # What this compiled, by gem, each its GemBuild by slice: empty before
      # #builds.
      attr_reader :fresh

      # Takes the gems of +packages+ that +kept+, a Phone, has, and gives the
      # block the gems to compile, which returns the
      # Fledge::MobileExtensions for them. +work+ is a folder of the build's.
      def initialize(packages, kept:, build_args:, work:, &extensions)
        @packages = packages
        @kept = kept
        @build_args = build_args
        @work = work
        @extensions = extensions
        @fresh = {} # : Hash[locked_gem, builds]
      end

      # Whether a gem has to be compiled.
      def lacking?
        @kept.records(@packages, build_args: @build_args).size < @packages.size
      end

      # The MobileExtensions::Built of every gem, against the runtime
      # unpacked at +tree+.
      def call(tree)
        builds = shared(builds(tree))
        slices = builds.values.flat_map(&:keys).uniq
        MobileExtensions::Built.of(builds.values, targets: slices.map { |slice| MobileExtensions::Target.named(slice) })
      end

      # Each gem's GemBuild by slice, by gem. A gem that was compiled earlier
      # with another copy of a library that a gem compiled now links, too,
      # from outside it is compiled again with that one, since the app has one
      # copy of it.
      def builds(tree)
        kept = @kept.builds(@packages, build_args: @build_args, into: File.join(@work, "vendored"))
        lacking = @packages.keys - kept.keys
        until lacking.empty?
          @fresh = @extensions.call(@packages.slice(*@fresh.keys, *lacking)).builds(tree)
          kept = kept.except(*@fresh.keys)
          lacking = clashing(kept)
        end
        kept.merge(@fresh)
      end

      # The gems of +kept+ that have a library from outside them whose name a
      # library of #fresh has with other bytes.
      private def clashing(kept)
        now = @fresh.values.flat_map { |build| foreign(build) }.to_h
        kept.select { |_, build| foreign(build).any? { |name, sum| now.fetch(name, sum) != sum } }.keys
      end

      # The slice and file name of each library from outside its gem that
      # +build+ has, and the digest of its bytes.
      private def foreign(build)
        build.flat_map { |slice, each| each.foreign_libraries.map { |library| [[slice, library.file], Digest::SHA256.file(library.path).digest] } }
      end

      # +builds+ with one library in place of each that several gems have
      # from outside them.
      private def shared(builds)
        seen = {} # : Hash[[[String, String], String], MobileExtensions::ForeignLibrary]
        builds.transform_values do |build|
          build.to_h do |slice, each|
            libraries = each.foreign_libraries.map { |library| seen[[[slice, library.file], Digest::SHA256.file(library.path).digest]] ||= library }
            [slice, each.with(foreign_libraries: libraries)]
          end
        end
      end
    end
  end
end
