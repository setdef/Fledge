# frozen_string_literal: true

module Fledge
  module Rpm
    # What a package needs or provides: a name, and a version it is held to,
    # if any, as rpm's headers write one.
    class Relation < Data.define(:name, :flags, :version) # :nodoc:
      # rpm's bits for a comparison (include/rpm/rpmds.h), for a feature of
      # rpm itself, and for a shell that a script before the installation
      # runs in.
      COMPARISONS = { "<" => 2, "<=" => 10, "=" => 8, ">=" => 12, ">" => 4 }.freeze
      FEATURE = 1 << 24
      SCRIPT = (1 << 8) | (1 << 9)

      # The Relation that +text+ says, such as <tt>gtk4 >= 4.6</tt>
      # (Config::Linux::RPM_DEPENDENCY). rpm reads a choice in parentheses,
      # such as <tt>(gtk4 or gtk3)</tt>, as one name.
      def self.parse(text)
        return new(name: text) if text.start_with?("(")

        name, comparison, version = text.split
        new(name: name.to_s, flags: COMPARISONS.fetch(comparison.to_s, 0), version: version.to_s)
      end

      # A feature of rpm's that reading the package takes, from +version+ of
      # rpm.
      def self.feature(name, version)
        new(name: "rpmlib(#{name})", flags: FEATURE | COMPARISONS.fetch("<="), version:)
      end

      # The library +soname+, for a 64-bit processor, as rpmbuild's generator
      # of dependencies (rpm's tools/elfdeps.cc) writes what a package
      # provides and needs: Fedora's and Red Hat's packages
      # provide each of their libraries so, and dnf finds which one does.
      # +symbols+ is a version of the library's symbols, or none.
      def self.library(soname, symbols: "")
        new(name: "#{soname}(#{symbols})(64bit)")
      end

      def initialize(name:, flags: 0, version: "")
        super
      end

      # Whether it is a choice between packages, which rpm reads from 4.12.
      def choice?
        name.start_with?("(")
      end
    end
  end
end
