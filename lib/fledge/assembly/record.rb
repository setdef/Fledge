# frozen_string_literal: true

require_relative "../entry"

module Fledge
  class Assembly
    # What the build knows of the mode of each file and folder it puts in
    # an app, and of each symbolic link, so that the app's archive is
    # written from that rather than from the disk, which may keep neither
    # (Fledge::Archive.pack).
    class Record # :nodoc:
      # A record of the app built in +folder+.
      def initialize(folder)
        @folder = folder
        @entries = {} # : Hash[String, Entry]
      end

      # Notes +entries+, whose paths are relative to +root+, which is the
      # app's folder or one inside it.
      def note(root, entries)
        under = root.delete_prefix(@folder).delete_prefix("/")
        entries.each do |entry|
          path = under.empty? ? entry.path : "#{under}/#{entry.path}"
          @entries[path] = entry.with(path:, content: "")
        end
      end

      # The entries noted, by their paths relative to the app's folder.
      def to_h
        @entries.dup
      end
    end
  end
end
