# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require_relative "runtime_builder/key"
require_relative "../lib/fledge/runtimes"

# The runtimes in a checkout's tmp/runtime that the check before a push
# (bin/check, tasks/check.rake) lets its integration tests take: those
# whose recorded key (RuntimeBuilder::Key) says a build made them from the
# checkout's files as they are. git ignores tmp/, so neither a checkout of
# another commit nor git clean removes a runtime an earlier commit's build
# left there, and a test that took it would pass or fail by that build
# instead of by the commit checked (#483). Of the key, the check compares
# the inputs that come from the checkout's files: its build and toolchain
# describe the computer, and a Linux runtime builds in a container whose
# compiler isn't the computer's.
class CheckoutRuntimes
  # The runtimes of the checkout at +root+, in its tmp/runtime.
  def initialize(root:)
    @root = root
    @work = File.join(root, "tmp", "runtime")
  end

  # Each archive in tmp/runtime built from other files than the
  # checkout's, by its path, with why: a clause that follows "because".
  def foreign
    reasons.compact
  end

  # Yields a folder it makes in the checkout's tmp/, with a hard link to
  # each archive built from the checkout's files and nothing else, and
  # removes the folder once the block ends. Answers what the block
  # answers.
  def linked
    tmp = File.join(@root, "tmp")
    FileUtils.mkdir_p(tmp)
    # A hard link, since a copy of each archive costs tens of megabytes
    # on every check. A hard link works only within one file system, so
    # the folder is beside tmp/runtime.
    Dir.mktmpdir("check-runtimes-", tmp) do |folder|
      current.each { |archive| File.link(archive, File.join(folder, File.basename(archive))) }
      yield folder
    end
  end

  private def current = reasons.filter_map { |archive, reason| archive unless reason }

  # Why each archive in tmp/runtime that a build recorded a key for is not
  # one built from the checkout's files, or nil when it is, by the
  # archive's path.
  private def reasons
    @reasons ||= Dir.glob("*#{RuntimeBuilder::Key::RECORD}", base: @work).sort.to_h do |record|
      archive = File.join(@work, "#{record.delete_suffix(RuntimeBuilder::Key::RECORD)}#{Fledge::Runtimes::EXTENSION}")
      [archive, key.mismatch(File.read(File.join(@work, record)), among: RuntimeBuilder::Key::INPUTS.keys)]
    end.select { |archive, _reason| File.file?(archive) }
  end

  # The key of a runtime built from the checkout's files now, for the
  # inputs that come from those files.
  private def key
    @key ||= RuntimeBuilder::Key.new(root: @root, describing: "", toolchain: {})
  end
end
