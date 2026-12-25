# frozen_string_literal: true

require_relative "../test_helper"
require "open3"

# Fledge::Binary::Pe against LLVM's llvm-readobj, over every PE file of the
# real Windows runtime, whose own llvm-readobj runs on Windows alone.
class BinaryPeReadobjTest < Minitest::Test
  def setup
    archive = FakeRuntime.windows_archive or skip "a Windows runtime's llvm-readobj runs on Windows, with the runtime built here"
    @dir = Dir.mktmpdir
    Fledge::Archive.unpack(archive, into: @dir)
    @top = Dir.glob(File.join(@dir, "*")).first
  end

  def teardown
    FileUtils.rm_rf(@dir) if @dir
  end

  def test_every_pe_file_of_the_runtime_reads_as_llvm_readobj_reads_it
    readobj = File.join(@top, "tools", "llvm-readobj.exe")
    files = Dir.glob(File.join(@top, "**", "*")).select { |path| File.file?(path) && Fledge::Binary.format_of(File.binread(path, 8).to_s) == :pe }

    refute_empty files
    files.each do |path|
      printed, status = Open3.capture2(readobj, "--file-headers", "--coff-imports", path, binmode: true)
      assert_predicate status, :success?, path
      found = Fledge::Binary::Pe.binary(File.binread(path), path)

      assert_equal readobj_facts(printed.scrub), [found.needed.sort, found.architectures, found.subsystem], path
    end
  end

  # The DLLs, processor, and subsystem +printed+ gives.
  private def readobj_facts(printed)
    needed = printed.scan(/^(?:Import|DelayImport) \{\s*\n\s*Name: (.+?)\s*$/).flatten.uniq.sort
    [needed, [printed[/^Arch: (\S+)/, 1]], printed[/^\s*Subsystem: \S+ \(0x(\h+)\)/, 1].to_i(16)]
  end
end
