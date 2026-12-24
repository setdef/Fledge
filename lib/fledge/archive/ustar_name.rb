# frozen_string_literal: true

module Fledge
  module Archive
    # Where a ustar header puts a path (POSIX.1-2001, "ustar Interchange
    # Format"): its last part in the 100 bytes of the name, and the folders
    # before it, when the name can't hold the whole, in the 155 bytes of
    # the prefix.
    module UstarName # :nodoc:
      # The name and the prefix of +path+, as bytes, or +nil+ when a ustar
      # header can't hold it.
      def self.split(path)
        bytes = path.b
        return [bytes, "".b] if bytes.bytesize <= 100

        at = bytes.index("/", bytes.bytesize - 101)
        [bytes.byteslice(at + 1, bytes.bytesize).to_s, bytes.byteslice(0, at).to_s] if at && at <= 155 && at + 1 < bytes.bytesize
      end
    end
  end
end
