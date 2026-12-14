# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require_relative "../../lib/fledge/archive"

# A phone's runtime, or this computer's, unpacked once for every test of a
# process that only reads it. Unpacking the iOS runtime took longer than
# most of test/integration/mobile_extensions_build_test.rb's tests do, and
# each of them did it for itself (issue 435). A test that changes the tree it
# works on unpacks a copy for itself.
#
# A test that wrote into the shared tree would change what every test
# after it reads, in an order that differs from run to run. So the tree
# is described as it is unpacked (UnpackedRuntimes::Tree#changes), and a
# test that used it can fail in its teardown, by name, when the tree
# differs from that description.
class UnpackedRuntimes
  # An unpacked archive: its top folder and what it held when unpacked.
  Tree = Struct.new(:root, :before) do
    # The paths whose kind, mode, size, modification time, or link differ from
    # what the archive unpacked, added or removed ones too.
    def changes
      now = UnpackedRuntimes.describe(root)
      (before.keys | now.keys).reject { |path| before[path] == now[path] }.sort
    end
  end

  # The trees of this process, which the process removes when it ends.
  def self.current = (@current ||= new)

  # What is at each path under +root+, the folder itself included, by
  # path: its kind, mode, size, modification time, and the path a link
  # leads to. Contents aren't read, so a tree of thousands of files takes
  # milliseconds.
  def self.describe(root)
    Dir.glob("**/*", File::FNM_DOTMATCH, base: root).reject { |path| File.basename(path) == "." }.push(".").to_h do |path|
      stat = File.lstat(File.join(root, path))
      [path, [stat.ftype, stat.mode, stat.size, stat.mtime.to_r, (File.readlink(File.join(root, path)) if stat.symlink?)]]
    end
  end

  def initialize
    @folder = Dir.mktmpdir("unpacked-runtimes")
    @trees = {}
    Minitest.after_run { FileUtils.rm_rf(@folder) }
  end

  # The Tree of the archive at +archive+, unpacked the first time it is
  # asked for.
  def tree(archive)
    @trees[archive] ||= begin
      into = Fledge::Archive.unpack(archive, into: File.join(@folder, @trees.size.to_s))
      root = File.join(into, Dir.children(into).first.to_s)
      Tree.new(root, self.class.describe(root))
    end
  end
end
