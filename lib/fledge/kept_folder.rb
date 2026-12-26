# frozen_string_literal: true

require "fileutils"
require_relative "file_lock"

module Fledge
  # Makes a folder of the cache once, and keeps it for every later build.
  module KeptFolder # :nodoc:
    # Returns +path+, a folder that the block makes when there is none: whole
    # or not at all, though a build may stop as it makes it, and once,
    # though two builds may want it at once. The block gets an empty folder
    # beside +path+ to work in, and returns the folder to keep, that one or
    # one inside it. +log+ is told that this waits for another build to
    # +make+ it, such as <tt>"unpack llvm-mingw"</tt>.
    def self.at(path, make:, log: nil)
      FileUtils.mkdir_p(File.dirname(path))
      FileLock.hold(path, log:, waiting: "waiting for another build to #{make}") do
        next if File.directory?(path)

        partial = "#{path}.part"
        FileUtils.rm_rf(partial)
        FileUtils.mkdir_p(partial)
        File.rename(yield(partial), path)
      ensure
        FileUtils.rm_rf(partial) if partial
      end
      path
    end
  end
end
