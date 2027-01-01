# frozen_string_literal: true

require_relative "msys2"

module Fledge
  class NativeBuild
    # The packages of MSYS2 that compiling gems takes on a Windows computer.
    #
    # Nothing in a compiler's output names a package of MSYS2. A gem's
    # gemspec can, in its metadata, for RubyInstaller, which installs those
    # packages before it compiles the gem.
    class Msys2Packages # :nodoc:
      # The metadata whose value is packages, separated by spaces, as
      # RubyInstaller reads it, and whether their names there lack the prefix of
      # the environment that compiles for the computer.
      LISTS = { "msys2_dependencies" => false, "msys2_mingw_dependencies" => true }.freeze

      # A package as pacman takes one: its name, and maybe the versions that
      # will do, as in <tt>libusb>=1.0.21</tt>. A build tells somebody to run a
      # command with these in it, and a gem's author wrote them, so nothing else
      # gets there.
      PACKAGE = /\A[a-z0-9@_+][a-z0-9@._+-]*(?:(?:[<>]=?|=)[a-z0-9][a-z0-9._+:~-]*)?\z/i

      # The packages that compile a gem for +computer+, a Fledge::Platform of
      # Windows.
      def self.compiling(computer)
        new(computer, tools: %w[make compiler], lists: LISTS)
      end

      # Those that compile one for another platform on +computer+. The compiler
      # isn't MSYS2's then, and links no library of the computer's.
      def self.cross_compiling(computer)
        new(computer, tools: %w[make], lists: {})
      end

      # The packages of +tools+, as Toolchain.missing names them, and of those
      # of a gem's metadata that are in +lists+ (LISTS).
      def initialize(computer, tools:, lists:)
        @prefix = Msys2::ENVIRONMENTS.fetch(computer.name).fetch(:package_prefix)
        @tools = tools
        @lists = lists
      end

      # The packages that have +tools+ (default: every one a build takes).
      def having(tools = @tools)
        tools.map { |tool| (tool == "compiler") ? "#{@prefix}-toolchain" : tool }
      end

      # The packages that a gem with +metadata+ asks for, by their whole names
      # (PACKAGE).
      def asked_by(metadata)
        @lists.flat_map do |list, prefixed|
          metadata[list].to_s.split.grep(PACKAGE).map { |name| prefixed ? "#{@prefix}-#{name}" : name }
        end
      end

      # Those of #asked_by that the MSYS2 at +root+ lacks, or none when its
      # pacman can't say. An installed package can stand for another name.
      def lacking(metadata, root:)
        asked = asked_by(metadata)
        return [] if asked.empty?

        asked & IO.popen([File.join(root, "usr", "bin", "pacman.exe"), "-T", *asked], err: File::NULL, &:readlines).map(&:strip)
      rescue SystemCallError
        []
      end
    end
  end
end
