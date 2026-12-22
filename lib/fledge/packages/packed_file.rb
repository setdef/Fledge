# frozen_string_literal: true

module Fledge
  class Packages
    # A file that a package holds: at +path+ in it, with the permissions
    # +mode+, and the bytes of the file at +source+, or else +content+.
    class PackedFile < Data.define(:path, :mode, :source, :content)
      ##
      # :attr_reader: path
      # Where the package holds it, with <tt>/</tt> between folders.

      ##
      # :attr_reader: mode
      # Its permissions, such as <tt>0o755</tt>.

      ##
      # :attr_reader: source
      # The file that holds its bytes, or +nil+.

      ##
      # :attr_reader: content
      # Its bytes, when no file holds them, or +nil+.

      # A file of +content+, which a program can run when +executable+.
      def self.of(path, content, executable: false)
        new(path:, mode: executable ? 0o755 : 0o644, source: nil, content:)
      end

      # Its bytes.
      def read
        content || File.binread(source.to_s)
      end
    end
  end
end
