# frozen_string_literal: true

require "fileutils"
require_relative "../download"
require_relative "../error"

module Fledge
  class Runtimes
    # The SHA256SUMS of a GitHub release, which lists the SHA-256 of each of
    # its other files: read from GitHub, never from a mirror, the first time
    # it is asked for, and from the cache after that, so that a later build
    # needs no network.
    class Sums # :nodoc:
      # +folder+ is the address of the release's files, and +path+ where the
      # cache keeps its SHA256SUMS. +waits+, +log+, and +env+ are what
      # Fledge::Download takes.
      def initialize(folder, path:, waits:, log:, env:)
        @folder = folder
        @path = path
        @waits = waits
        @log = log
        @env = env
      end

      # Every SHA-256 the release lists, by the file's name. Raises
      # Fledge::Download::Missing when the release answers that it has no
      # such file.
      def listed
        @listed ||= kept || fetched
      end

      # #listed, read without the network, or +nil+ when this computer has
      # never read it.
      def kept
        parse(File.read(@path), @path) if File.file?(@path)
      end

      private def fetched
        @log&.puts "Downloading #{SUMS} from #{@folder}"
        url = "#{@folder}/#{SUMS}"
        text = Download.read(url, waits: @waits, log: @log, env: @env)
        parse(text, url).tap { keep(text) }
      end

      # Writes +text+ where the cache keeps the release's SHA256SUMS, whole
      # or not at all, since a build after this one trusts it.
      private def keep(text)
        FileUtils.mkdir_p(File.dirname(@path))
        partial = "#{@path}.#{Process.pid}.part"
        File.write(partial, text)
        File.rename(partial, @path)
      end

      # The SHA-256 of each file +text+ (read from +source+) lists.
      private def parse(text, source)
        sums = {} # : Hash[String, String]
        text.each_line(chomp: true).with_index(1) do |line, number|
          next if line.strip.empty?

          sum = SUM.match(line) or raise Error, "#{source} is not a #{SUMS} file: its line #{number} is not a SHA-256 and a file name."
          sums[sum[:name].to_s] = sum[:sha256].to_s.downcase
        end
        sums
      end
    end
  end
end
