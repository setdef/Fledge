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
    # never replace each other's. Beside each is the SHA-256 it was joined
    # with, and one that no longer has it is joined again.
    class Joined # :nodoc:
      def initialize(cache, log:)
        @cache = cache
        @log = log
      end

      # The runtime of +platform+ that the archives +kit+ and +outfit+ make,
      # named +name+. Processes that want one at once take turns, so it is
      # joined once.
      def call(platform, kit:, outfit:, name:)
        folder = File.join(@cache, Digest::SHA256.file(kit).hexdigest)
        path = File.join(folder, name)
        FileUtils.mkdir_p(folder)
        FileLock.hold(path, log: @log, waiting: "waiting for another build to join #{name}") do
          join(platform, kit, outfit, path) unless whole?(path)
        end
        path
      end

      private def join(platform, kit, outfit, path)
        RuntimeJoin.new(platform).call(kit:, outfit:, to: path)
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
