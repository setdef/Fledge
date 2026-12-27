# frozen_string_literal: true

require "fileutils"
require "rubygems"
require "rubygems/package"
require "stringio"

module Fledge
  class Packages
    # A gem's file that is the same bytes on every system that writes it
    # from the same files with one version of RubyGems. RubyGems gives each
    # file in it one time already.
    class RepeatableGem < Gem::Package
      # Writes the gem of +spec+, whose files are in the folder +staging+,
      # into the folder +to+, and returns its path.
      def self.write(spec, staging, to:)
        # Gem::Package reads each file relative to the current folder.
        built = Gem::DefaultUserInteraction.use_ui(Gem::SilentUI.new) { Dir.chdir(staging) { File.expand_path(build(spec)) } }
        File.join(to, File.basename(built)).tap { |path| FileUtils.mv(built, path) }
      end

      # Compresses what the block writes, as Gem::Package does, and has the
      # gzip header's byte for the system that wrote it (RFC 1952) say that
      # it is unknown.
      def gzip_to(io, &)
        compressed = StringIO.new("".b)
        super(compressed, &)
        bytes = compressed.string
        bytes.setbyte(9, 0xFF)
        io.write(bytes)
      end
    end
  end
end
