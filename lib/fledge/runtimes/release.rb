# frozen_string_literal: true

require "digest"
require "fileutils"
require_relative "../download"
require_relative "../error"
require_relative "../version"

module Fledge
  class Runtimes
    # This Fledge's release, as a source of the two parts of a runtime: the
    # kit, which the release publishes, and the archive of Outfit's that the
    # kit says it was tested with, which Outfit's release does. Each is
    # downloaded into the cache, from a mirror of the release when one is
    # set, and kept only once its SHA-256 is the one that pins it: the
    # release's SHA256SUMS for the kit, and the kit for Outfit's archive.
    class Release # :nodoc:
      def initialize(releases:, mirror:, cache:, sums:, waits:, log:, env:)
        @releases = releases
        # With no slash at its end: split drops the empty parts there.
        @mirror = mirror.split("/").join("/")
        @cache = cache
        @sums = sums
        @waits = waits
        @log = log
        @env = env
      end

      # The SHA-256 the release lists for +name+, or +nil+ when it lists
      # none, from the release's SHA256SUMS: the cache's, or else the one on
      # GitHub, which this then keeps.
      def sum(name)
        released[name]
      end

      # Every SHA-256 the release lists, by the file's name, from the cache
      # or else from GitHub.
      def kit_sums
        released
      end

      # Every SHA-256 the release lists, by the file's name, read without
      # the network, or +nil+ when this computer has no SHA256SUMS of it.
      def kept_sums
        path = @sums || kept
        parse(File.read(path), path) if File.file?(path)
      end

      # The kit +name+, whose SHA-256 is +sha256+, in the cache. The log
      # says it is downloading +as+.
      def kit(name, sha256, as: name)
        cached = File.join(@cache, name)
        return cached if cached?(cached, sha256, "the v#{VERSION} release's #{SUMS}")

        fetch(name, cached, sha256, "#{@releases}/v#{VERSION}", "the v#{VERSION} release's #{SUMS} lists", as:) do |error|
          no_longer_available(name, error)
        end
      end

      # The file +name+ that the release publishes beside its kits, which
      # +note+ describes, in the cache, checked as a kit is.
      def companion(name, note:)
        sha256 = sum(name) or raise Error, "The v#{VERSION} release's #{SUMS} lists no #{name}, which is #{note}."
        kit(name, sha256, as: "#{name}, #{note},")
      end

      # The kit +name+ when the cache has it, as the release's SHA256SUMS on
      # this computer lists it, or +nil+.
      def kit_at_hand(name)
        cached = File.join(@cache, name)
        sha256 = kept_sums&.[](name)
        cached if sha256 && File.file?(cached) && Digest::SHA256.file(cached).hexdigest == sha256
      end

      # The archive of Outfit's that +kit+ (a Fledge::RuntimeJoin::Kit) was
      # tested with, in the cache, under its SHA-256, so that a later Fledge
      # on the same ruby takes it from there.
      def outfit(kit)
        cached = outfit_path(kit)
        return cached if cached?(cached, kit.sha256, "the kit")

        fetch(kit.name, cached, kit.sha256, File.dirname(kit.url), "#{kit.path} was tested with one whose SHA-256 is") do |error|
          "#{error.message}. Outfit's release #{kit.release} no longer has #{kit.name}, which Fledge #{VERSION} builds on. " \
            "Upgrade Fledge: its releases are listed at #{RELEASES_PAGE}."
        end
      end

      # #outfit when the cache has it, or +nil+.
      def outfit_at_hand(kit)
        cached = outfit_path(kit)
        cached if File.file?(cached) && Digest::SHA256.file(cached).hexdigest == kit.sha256
      end

      # The program at +url+, which +note+ describes, in the cache, under
      # its SHA-256, downloaded from the mirror, or else from +url+.
      def tool(url, sha256:, note:)
        name = File.basename(url)
        cached = File.join(@cache, "tools", sha256, name)
        return cached if cached?(cached, sha256, "the SHA-256 Fledge pins")

        fetch(name, cached, sha256, File.dirname(url), "Fledge #{VERSION} pins", as: "#{name}, #{note},") do |error|
          "#{error.message}. It is #{note}, which Fledge #{VERSION} downloads from there. Upgrade Fledge: " \
            "its releases are listed at #{RELEASES_PAGE}."
        end
      end

      # The paths of +files+, each a Hash of what #tool takes.
      def tools(files)
        files.map { |file| tool(file.fetch(:url), sha256: file.fetch(:sha256), note: file.fetch(:note)) }
      end

      private def outfit_path(kit)
        File.join(@cache, "outfit", kit.sha256, kit.name)
      end

      private def cached?(path, sha256, pinned_by)
        return false unless File.file?(path)
        return true if Digest::SHA256.file(path).hexdigest == sha256

        @log&.puts "#{path} does not match #{pinned_by}; downloading it again"
        false
      end

      # Downloads +name+ to +destination+ from the mirror, where the release
      # that holds the kit keeps both parts, or else from +origin+. A mirror
      # that fails is not passed over. The block gives the message for a
      # file that +origin+ answers is not there.
      private def fetch(name, destination, sha256, origin, expected, as: name)
        folder = @mirror.empty? ? origin : "#{@mirror}/v#{VERSION}"
        @log&.puts "Downloading #{as} from #{folder}"
        Download.save("#{folder}/#{name}", to: destination, sha256:, waits: @waits, log: @log, env: @env)
      rescue Download::Mismatch => e
        raise if @mirror.empty?

        raise Error, "FLEDGE_RUNTIME_MIRROR is #{@mirror}, whose #{name} has SHA-256 #{e.actual}, but #{expected} #{e.expected}. " \
          "The mirror does not hold the file that was released; nothing was saved."
      rescue Download::Missing => e
        raise Error, yield(e) if @mirror.empty?

        raise Error, "FLEDGE_RUNTIME_MIRROR is #{@mirror}: #{e.message}"
      rescue Error => e
        raise if @mirror.empty?

        raise Error, "FLEDGE_RUNTIME_MIRROR is #{@mirror}: #{e.message}"
      end

      # The message for a file that the release answers is not there: what
      # the answer was, that the file is gone, and what a person can do. It
      # claims nothing of why the file is gone, or of a newer version.
      private def no_longer_available(name, error)
        "#{error.message}. Fledge #{VERSION}'s #{name} is no longer available there. Upgrade Fledge: its releases are listed at #{RELEASES_PAGE}. " \
          "To build on runtimes you built yourself (rake runtime), set FLEDGE_RUNTIME_DIR to a folder of them and FLEDGE_RUNTIME_DIR_UNCHECKED=1."
      end

      private def released
        @released ||= kept_sums || fetched_sums
      end

      # Where the cache keeps this version's release's SHA256SUMS.
      private def kept
        File.join(@cache, "v#{VERSION}", SUMS)
      end

      private def fetched_sums
        folder = "#{@releases}/v#{VERSION}"
        @log&.puts "Downloading #{SUMS} from #{folder}"
        url = "#{folder}/#{SUMS}"
        text = begin
          Download.read(url, waits: @waits, log: @log, env: @env)
        rescue Download::Missing => e
          raise Error, no_longer_available(SUMS, e)
        end
        parse(text, url).tap { keep(text) }
      end

      # Writes +text+ where the cache keeps the release's SHA256SUMS, whole
      # or not at all, since a build after this one trusts it.
      private def keep(text)
        FileUtils.mkdir_p(File.dirname(kept))
        partial = "#{kept}.#{Process.pid}.part"
        File.write(partial, text)
        File.rename(partial, kept)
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
