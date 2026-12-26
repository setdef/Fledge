# frozen_string_literal: true

require "digest"
require "fileutils"
require_relative "../file_lock"
require_relative "../runtime_join"

module Fledge
  class Runtimes
    # The runtimes this computer has joined, in the cache: each under the
    # name Fledge gives it, in a folder named for its kit's SHA-256, which
    # stands for the pair, so that builds with different kits of one version
    # never replace each other's, or, on a ruby the project chose, for its
    # kit's and that ruby's mark together (Found). Beside each is the SHA-256 it was joined
    # with, and one that no longer has it is joined again.
    class Joined # :nodoc:
      def initialize(cache, log:)
        @cache = cache
        @log = log
      end

      # The runtime of +platform+ that +kit+ and the ruby +found+ make, named
      # +name+. The block is what RuntimeJoin#call gives the folder to.
      # Processes that want one at once take turns, so it is joined once.
      def call(platform, kit:, found:, name:, &)
        folder = File.join(@cache, pair(kit, found))
        path = File.join(folder, name)
        FileUtils.mkdir_p(folder)
        FileLock.hold(path, log: @log, waiting: "waiting for another build to join #{name}") do
          join(platform, kit, found, path, &) unless whole?(path)
        end
        path
      end

      private def pair(kit, found)
        sha256 = Digest::SHA256.file(kit.path).hexdigest
        found.mark ? Digest::SHA256.hexdigest("#{sha256} #{found.mark}") : sha256
      end

      private def join(platform, kit, found, path, &)
        RuntimeJoin.new(platform).call(kit: kit.path, outfit: found.path, to: path, ruby: found.ruby, &)
        partial = "#{record(path)}.part"
        File.write(partial, Digest::SHA256.file(path).hexdigest)
        File.rename(partial, record(path))
      end

      private def record(path)
        "#{path}.sha256"
      end

      private def whole?(path)
        return false unless File.file?(path) && File.file?(record(path))
        return true if Digest::SHA256.file(path).hexdigest == File.read(record(path))

        @log&.puts "#{path} is damaged; joining it again"
        false
      end
    end
  end
end
