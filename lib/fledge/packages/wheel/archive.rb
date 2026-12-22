# frozen_string_literal: true

require_relative "../package"

require "digest"
require "rubygems"

module Fledge
  class Packages
    class Wheel < Package
      # The ZIP file a wheel is (the Python Packaging User Guide, "Binary
      # distribution format"), written by rubyzip, with the RECORD that
      # lists each file's SHA-256. PyPI refuses a ZIP whose entries have
      # data descriptors, and rubyzip writes none into a file.
      class Archive
        # The wheel at +path+, whose dist-info folder is +info+.
        def initialize(path, info:)
          @path = path
          @info = info
        end

        # Writes +files+, each a PackedFile, and RECORD after them.
        def write(files)
          # rubyzip loads with the first wheel a build writes.
          require "zip"
          time = Zip::DOSTime.from_time(Time.at(Gem.source_date_epoch.to_i))
          Zip::OutputStream.open(@path) do |zip|
            rows = files.map { |file| add(zip, file, time) }
            add(zip, PackedFile.of("#{@info}/RECORD", [*rows, "#{@info}/RECORD,,\n"].join), time)
          end
        end

        # Adds +file+, and returns its line of RECORD.
        private def add(zip, file, time)
          data = file.read
          zip.put_next_entry(entry(file, data.bytesize, time))
          zip << data
          "#{quoted(file.path)},sha256=#{[Digest::SHA256.digest(data)].pack('m0').tr('+/', '-_').delete('=')},#{data.bytesize}\n"
        end

        private def entry(file, size, time)
          Zip::Entry.new(@path, file.path, size:, time:).tap do |entry|
            entry.unix_perms = file.mode
            # Python's zipfile reads a name as UTF-8 only with this flag.
            entry.gp_flags |= Zip::Entry::EFS
          end
        end

        # RECORD is a CSV file.
        private def quoted(path)
          path.match?(/[",\r\n]/) ? "\"#{path.gsub('"', '""')}\"" : path
        end
      end
    end
  end
end
