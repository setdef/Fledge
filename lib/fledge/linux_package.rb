# frozen_string_literal: true

require "rubygems"
require_relative "binary"
require_relative "linux_package/desktop"
require_relative "linux_package/guard"
require_relative "linux_package/shell"
require_relative "linux_package/tree"

module Fledge
  # What an app is as a package of a Linux distribution's package manager,
  # whatever the package's format: its name, its version, where its files
  # go, and how a person reaches it.
  module LinuxPackage # :nodoc:
    # The layout of +app+'s package: Desktop for a windowed app, and Shell
    # for a console app, which raises Fledge::Error when no package can have
    # its commands.
    def self.layout(app)
      app.identity.windowed? ? Desktop.new(identity: app.identity) : Shell.of(app)
    end

    # +version+ as Debian's and Red Hat's package managers both sort it: a
    # pre-release keeps the spelling it has in +version+, after a tilde,
    # which sorts before the release, as <tt>1.2.3~beta.1</tt> sorts before
    # <tt>1.2.3</tt>. A hyphen and a dot both begin it, so
    # <tt>1.2.3-beta.1</tt> and <tt>1.2.3.beta.1</tt> give the same. A hyphen
    # before a digit is RubyGems' own prerelease, so <tt>1.2.3-1</tt> gives
    # <tt>1.2.3~pre.1</tt>.
    def self.version(version)
      release, pre = version.split("-", 2)
      spelled = pre&.match?(/\A[A-Za-z]/) ? "#{release}.#{pre.tr('-', '.')}" : version
      Gem::Version.new(spelled).to_s.sub(/\.(?=[A-Za-z])/, "~")
    end

    # +text+ on one line, as a field of a package's holds it.
    def self.line(text)
      text.gsub(/\s+/, " ").strip
    end

    # The compiled files in the app's folder +folder+ that the app can load
    # on the processor +cpu+, each a Fledge::Binary by its path. A gem for
    # every platform carries files for other processors, and Mach-O and PE
    # files, which Linux never loads.
    def self.compiled_files(folder, cpu:)
      paths = Dir.glob("**/*", base: folder).map { |path| File.join(folder, path) }.select { |path| elf?(path) }
      Binary.read(paths).select { |_, binary| binary.for?(cpu) }
    end

    private_class_method def self.elf?(path)
      File.file?(path) && !File.symlink?(path) && Binary.format_of(File.binread(path, 8).to_s) == :elf
    end
  end
end
