# frozen_string_literal: true

module Fledge
  # Makes processes that write one file take turns.
  module FileLock
    # Calls the block holding the lock on the file at +path+, an empty file
    # beside it named for it with <tt>.lock</tt> added, which every process
    # that writes +path+ takes in turn (flock, as Cargo locks its package
    # cache), and returns what the block returns. Says +waiting+ on +log+,
    # when one is given, before it waits for another process.
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::FileLock.hold("cache/ruby.tar.gz", waiting: "waiting") { download }
    #--
    # SPDX-SnippetEnd
    #++
    def self.hold(path, waiting:, log: nil)
      File.open("#{path}.lock", File::RDWR | File::CREAT, 0o644) do |lock|
        unless lock.flock(File::LOCK_EX | File::LOCK_NB)
          log&.puts waiting
          lock.flock(File::LOCK_EX)
        end
        yield
      end
    end
  end
end
