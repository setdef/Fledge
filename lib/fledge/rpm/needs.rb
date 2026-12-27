# frozen_string_literal: true

require_relative "../binary"
require_relative "../linux_package"
require_relative "relation"
require_relative "typelibs"

module Fledge
  module Rpm
    # What an app needs of the system, as an .rpm asks dnf for it: the glibc
    # and the libstdc++ without which it can't run, so that dnf refuses an
    # older system, saying why, and the libraries, typelibs, and packages
    # that fledge.kdl lists, which dnf installs with it.
    class Needs < Data.define(:glibc, :libraries, :typelibs, :packages, :folder, :cpu) # :nodoc:
      # GCC's C++ library, and the families of its symbol versions.
      LIBSTDCXX = "libstdc++.so.6"
      FAMILIES = %w[GLIBCXX CXXABI].freeze

      def to_a
        [
          Relation.new(name: "glibc", flags: Relation::COMPARISONS.fetch(">="), version: glibc),
          *libstdcxx,
          *libraries.map { |soname| Relation.library(soname) },
          *typelibs.filter_map { |typelib| (package = Typelibs.package(typelib)) && Relation.new(name: package) },
          *packages.map { |package| Relation.parse(package) },
        ].uniq
      end

      # Tells +log+ of the typelibs that the package can't ask for, and what
      # to write.
      def warn(log)
        unknown = typelibs.reject { |typelib| Typelibs.package(typelib) }
        return if unknown.empty?

        log&.puts "fledge build: warning: the .rpm doesn't ask dnf for #{unknown.join(', ')}, since fledge doesn't know which package of Fedora's has it. " \
          "Name each one's package in rpm-depends, in fledge.kdl's linux node, such as linux { rpm-depends \"gtk4\" }, unless it is there. " \
          "On Fedora, dnf provides '*/#{unknown.first}.typelib' says which it is."
      end

      # The newest version of each family that a compiled file of the app's
      # needs, unless the app brings the library. The distributions' packages
      # provide each version by its name.
      private def libstdcxx
        compiled = LinuxPackage.compiled_files(folder, cpu:).values
        return [] if compiled.any? { |binary| binary.soname == LIBSTDCXX }

        versions = compiled.flat_map { |binary| binary.symbol_versions.slice(*FAMILIES).map { |family, version| "#{family}_#{version}" } }
        Binary::Elf.newest(versions).map { |family, version| Relation.library(LIBSTDCXX, symbols: "#{family}_#{version}") }
      end
    end
  end
end
