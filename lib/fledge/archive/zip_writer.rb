# frozen_string_literal: true

require_relative "../error"

module Fledge
  module Archive
    # Writes a <tt>.zip</tt> of Members with rubyzip: each file, and each
    # folder that holds nothing, with every name in UTF-8 and flagged as
    # such, as .NET's +ZipFile+ writes a folder, and with no modes. A <tt>.zip</tt> is a
    # Windows app's, which holds no symbolic link. It reads one file at a
    # time, a piece at a time, and never holds a whole file. Its memory still
    # rises with the app's size, and levels off, and grows with the number of
    # files, whose entries rubyzip keeps for the directory at the end.
    class ZipWriter # :nodoc:
      PIECE = 65_536

      def initialize(path)
        @path = path
      end

      def write(members)
        # rubyzip loads with the first .zip a build writes.
        require "zip"
        held = members.to_set { |member| File.dirname(member.name) }
        Zip::OutputStream.open(@path) do |zip|
          members.each { |member| add(zip, member) unless held.include?(member.name) }
        end
      end

      private def add(zip, member)
        case member.type
        when :symlink
          raise Error, "#{member.name} is a symbolic link, which a .zip for Windows cannot hold. Replace it with what it points to."
        when :directory then zip.put_next_entry(entry(member, "#{member.name}/"))
        else
          zip.put_next_entry(entry(member, member.name))
          copy(zip, member.source)
        end
      end

      # A piece of this many bytes at a time, so that no file is held whole.
      private def copy(zip, source)
        File.open(source, "rb") do |file|
          piece = String.new(capacity: PIECE)
          zip << piece while file.read(PIECE, piece)
        end
      end

      private def entry(member, name)
        Zip::Entry.new(@path, name, size: member.size, time: Zip::DOSTime.from_time(Time.at(member.time))).tap do |entry|
          # No modes, on any computer: Windows has none, and rubyzip
          # would record them where the app is built on a computer that
          # does.
          entry.fstype = Zip::FSTYPE_FAT
          entry.gp_flags |= Zip::Entry::EFS
        end
      end
    end
  end
end
