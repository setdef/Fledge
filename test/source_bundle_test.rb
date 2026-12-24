# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/license_audit"

# The source bundle a release publishes beside a runtime, and the folder
# of sources the runtime carries: each BUILD.txt in them names paths that
# lead to files.
class SourceBundleTest < Minitest::Test
  OUTFIT_RELEASE = "https://github.com/outfit-rb/builds/releases/download"
  OBJECT = "notices/outfit/sources/glibc/relink/bin/ruby/main.o"

  def setup
    @directory = Dir.mktmpdir("source-bundle-test")
    @runtime = File.join(@directory, "runtime")
    @downloads = File.join(@directory, "downloads")
    @sources = write_sources
    outfit_runtime
  end

  def teardown
    FileUtils.rm_rf(@directory)
  end

  def test_an_arm64_opt_in_bundle_holds_the_glibc_source_of_the_runtime_beside_it
    top = unpack(bundle("aarch64-linux"))

    assert_equal "relink me", File.read(File.join(top, "outfit/sources/glibc/relink/bin/ruby/main.o"))
    assert_equal files(File.join(@runtime, "notices/outfit/sources/glibc")), files(File.join(top, "outfit/sources/glibc"))
    assert_path_exists File.join(top, "sources/fledge-programs/BUILD.txt")
    assert_equal files(File.join(top, "sources")), files(carried(bundle("aarch64-linux")))
  end

  def test_the_readme_says_where_the_source_is_that_the_bundle_lacks
    top = unpack(bundle("aarch64-linux"))
    readme = File.read(File.join(top, "README.txt"))

    refute_path_exists File.join(top, "outfit/sources/libxcrypt")
    assert_includes readme, "  outfit/sources/glibc/  glibc's start code"
    assert_includes readme, "  notices/outfit/sources/libxcrypt/\n"
    refute_includes readme, "  notices/outfit/sources/glibc/\n"
    assert_includes readme, "  #{OUTFIT_RELEASE}/v9.9/ruby-9.9.sources.tar.gz\n"
    refute_includes readme, "complete corresponding"
  end

  def test_a_bundle_with_no_glibc_start_code_holds_none_of_outfits_sources
    top = unpack(bundle("x86_64-linux"))

    refute_path_exists File.join(top, "outfit")
    assert_includes File.read(File.join(top, "README.txt")), "  notices/outfit/sources/glibc/\n"
  end

  def test_a_bundle_whose_runtime_carries_none_of_its_sources_does_not_say_it_does
    carrying = "also carries each folder under"

    assert_includes File.read(File.join(unpack(bundle("aarch64-linux")), "README.txt")), carrying
    refute_includes File.read(File.join(unpack(bundle("x64-mingw-ucrt", opt_in: false)), "README.txt")), carrying
  end

  def test_a_runtime_without_the_glibc_source_gets_neither_the_folder_nor_the_bundle
    FileUtils.rm_rf(File.join(@runtime, "notices/outfit/sources/glibc"))

    assert_leads_nowhere "outfit/sources/glibc"
  end

  def test_a_path_in_outfits_build_instructions_that_leads_nowhere_fails_both
    File.delete(File.join(@runtime, OBJECT))

    assert_leads_nowhere "relink/bin/ruby/main.o"
  end

  def test_a_path_in_fledges_build_instructions_that_leads_nowhere_fails_both
    File.delete(File.join(@runtime, "notices/outfit/sources/glibc/BUILD.txt"))
    FileUtils.rm_rf(File.join(@runtime, "notices/outfit/sources/glibc/relink"))

    assert_leads_nowhere "../../outfit/sources/glibc/"
  end

  def test_outfits_notices_without_the_address_of_its_sources_fail_the_bundle
    File.write(File.join(@runtime, "notices/outfit/NOTICES.txt"), "The ruby\n")

    error = assert_raises(RuntimeError) { write(bundle("aarch64-linux")) }

    assert_includes error.message, "notices/outfit/NOTICES.txt gives no address"
  end

  private def assert_leads_nowhere(path)
    [-> { write(bundle("aarch64-linux")) }, -> { carried(bundle("aarch64-linux")) }].each do |build|
      assert_includes assert_raises(RuntimeError, &build).message, path
    end
  end

  private def bundle(platform, opt_in: true)
    LicenseAudit::SourceBundle.new(platform:, sources: @sources, downloads: @downloads, opt_in:)
  end

  private def write(bundle)
    bundle.write(File.join(@directory, "release"), version: "0.0.0", runtime: @runtime)
  end

  private def unpack(bundle)
    into = Dir.mktmpdir("unpacked", @directory)
    top = Fledge::Archive.unpack(write(bundle), into: File.join(into, "bundle"))
    File.join(top, Dir.children(top).fetch(0))
  end

  # The folder of sources the runtime carries once +bundle+ copies into it.
  private def carried(bundle)
    FileUtils.rm_rf(File.join(@runtime, "notices/sources"))
    bundle.copy_into(@runtime)
  end

  private def files(root)
    Dir.glob("**/*", base: root).select { |path| File.file?(File.join(root, path)) }.sort
  end

  private def put(path, content)
    full = File.join(@runtime, path)
    FileUtils.mkdir_p(File.dirname(full))
    File.write(full, content)
  end

  # What Outfit's ruby keeps in a runtime: its notices, and the sources of
  # its libraries and of glibc's start code, with glibc's BUILD.txt giving
  # its path from the folder of Outfit's ruby.
  private def outfit_runtime
    put "notices/outfit/NOTICES.txt", "Its source is at\n\n  #{OUTFIT_RELEASE}/TAG/ruby-9.9.sources.tar.gz\n"
    put "notices/outfit/sources/libxcrypt/BUILD.txt", "how it was built\n"
    put "notices/outfit/sources/glibc/BUILD.txt", "  gcc notices/sources/glibc/relink/bin/ruby/main.o -o bin/ruby\n"
    put OBJECT, "relink me"
  end

  # A sources.yml whose pins of AppImage's runtime, libfuse, and NSIS are
  # small files already in the download cache, with an outfit pin.
  private def write_sources
    path = File.join(@directory, "sources.yml")
    ruby = { "url" => "#{OUTFIT_RELEASE}/v9.9/ruby-9.9.tar.gz" }
    platforms = %w[aarch64-linux x86_64-linux x64-mingw-ucrt].to_h { |platform| [platform, { "default" => ruby, "optin" => ruby }] }
    File.write(path, JSON.generate(pins.merge("outfit" => { "platforms" => platforms })))
    path
  end

  private def pins
    {
      "appimage-runtime" => { "version" => "20251108", "commit" => "dd6cebed", "source" => pin("type2-runtime.tar.gz") },
      "libfuse" => { "version" => "3.15.0", **pin("fuse-3.15.0.tar.xz") },
      "nsis" => { "version" => "9.9.9", "source" => pin("nsis-src.tar.bz2"), "binary" => pin("nsis.zip") },
      "squashfuse" => { "version" => "9.9.9", "url" => "https://example.com/squashfuse.tar.gz", "sha256" => "1" * 64 },
      "appimage-zlib" => { "version" => "9.9", "url" => "https://example.com/zlib.tar.gz", "sha256" => "2" * 64 },
      "alpine-packages" => %w[gcc musl-dev zstd-static mimalloc2-dev meson samurai].to_h { |name| [name, "1.0-r0"] },
    }
  end

  private def pin(name)
    content = "pretend #{name}"
    folder = File.join(@downloads, Digest::SHA256.hexdigest(content))
    FileUtils.mkdir_p(folder)
    File.write(File.join(folder, name), content)
    { "url" => "https://example.com/#{name}", "sha256" => Digest::SHA256.hexdigest(content) }
  end
end
