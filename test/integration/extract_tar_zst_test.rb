# frozen_string_literal: true

require "open3"
require "tmpdir"
require_relative "../test_helper"
require_relative "../../tasks/runtime_builder"

# RuntimeBuilder#extract_tar_zst, with the real zstd and tar, on a
# Zstandard-compressed tarball padded after its end marker, where tar
# stops reading, so that tar always quits while zstd is still writing, as
# it does now and then on any tarball.
class ExtractTarZstTest < Minitest::Test
  def tarball(folder)
    FileUtils.mkdir_p(File.join(folder, "pkg", "bin"))
    File.binwrite(File.join(folder, "pkg", "bin", "tool.exe"), "the program\r\n")
    File.binwrite(File.join(folder, "pkg", ".PKGINFO"), "left out")
    archive = File.join(folder, "pkg.tar.zst")
    tar, tarred = Open3.capture2("tar", "-cf", "-", "-C", folder, "pkg", binmode: true)
    _, zstd = Open3.capture2("zstd", "-q", "--long=31", "-o", archive, stdin_data: tar + ("\0" * (5 << 20)), binmode: true)
    assert [tarred, zstd].all?(&:success?), "could not write #{archive}"
    archive
  end

  def test_unpacks_a_padded_tarball_and_leaves_out_what_tar_is_told_to
    skip "no zstd on this computer" unless system("zstd", "--version", out: File::NULL, err: File::NULL)

    Dir.mktmpdir do |folder|
      into = File.join(folder, "unpacked")
      FileUtils.mkdir_p(into)

      RuntimeBuilder.new(platform: Fledge::Platform.find("x64-mingw-ucrt")).extract_tar_zst(tarball(folder), into, "--exclude=.PKGINFO")

      assert_equal "the program\r\n", File.binread(File.join(into, "pkg", "bin", "tool.exe"))
      refute_path_exists File.join(into, "pkg", ".PKGINFO")
    end
  end

  def test_fails_for_an_archive_tar_cannot_read
    skip "no zstd on this computer" unless system("zstd", "--version", out: File::NULL, err: File::NULL)

    Dir.mktmpdir do |folder|
      archive = File.join(folder, "bad.tar.zst")
      _, zstd = Open3.capture2("zstd", "-q", "-o", archive, stdin_data: "not a tarball" * 1000, binmode: true)
      assert_predicate zstd, :success?

      error = assert_raises(RuntimeError) { RuntimeBuilder.new(platform: Fledge::Platform.find("x64-mingw-ucrt")).extract_tar_zst(archive, folder) }
      assert_includes error.message, "could not unpack"
    end
  end
end
