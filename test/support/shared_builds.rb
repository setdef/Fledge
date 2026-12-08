# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require "tmpdir"
require_relative "../../tasks/parallel_runs"

# The builds that the test processes of one run make once and share
# (issue 307, requirement 29). tasks/parallel_runs.rb runs one file's
# tests in several processes at once and names one folder for all of them
# in ParallelRuns::BUILDS; a process run on its own gets a folder of its
# own, removed when it ends. Each build is kept under a key its callers
# choose: the first process to ask for a key builds while it holds the
# key's lock, and every other waits on that lock, then takes the paths
# the first recorded. A lock, not a build made before the processes
# start, since only the tests know what they build, and a process builds
# only what its own tests ask for.
class SharedBuilds
  # The folder the builds are kept in.
  attr_reader :root

  # The builds this process shares: those of the folder +env+ names, or
  # a folder of this process's own.
  def self.at(env)
    new(env.fetch(ParallelRuns::BUILDS) do
      Dir.mktmpdir("built-apps").tap { |dir| Minitest.after_run { FileUtils.rm_rf(dir) } }
    end)
  end

  # The builds of this process's run.
  def self.current = (@current ||= at(ENV))

  def initialize(root)
    @root = root
  end

  # The paths the block returned when a process first asked for +key+,
  # given an empty folder of the key's own to build in. A block that
  # raises records nothing, so the next process to ask builds again, and
  # fails for itself.
  def fetch(key)
    entry = File.join(@root, Digest::SHA256.hexdigest(key)[0, 16])
    record = "#{entry}.json"
    File.open("#{entry}.lock", File::RDWR | File::CREAT) do |lock|
      lock.flock(File::LOCK_EX)
      return JSON.parse(File.read(record)) if File.file?(record)

      FileUtils.rm_rf(entry)
      FileUtils.mkdir_p(entry)
      yield(entry).tap { |paths| File.write(record, JSON.generate(paths)) }
    end
  end
end
