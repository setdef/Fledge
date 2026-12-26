# frozen_string_literal: true

require_relative "test_helper"
require "open3"

# Fledge::AppImage on macOS and Linux, where AppImages are written: the
# runtime, then the SquashFS that mksquashfs wrote of the app's folder
# laid out as an AppDir, read back with unsquashfs. installed.yml runs a
# real one, with FUSE and without (.github/scripts/deliver-appimage.sh).
# Without mksquashfs the tests skip, unless FLEDGE_REQUIRE_MKSQUASHFS is
# set, as CI sets it on macOS and Linux.
class AppImageTest < Minitest::Test
  RUNTIME = Fledge::Entry.file("appimage-runtime", "\x7FELF#{'runtime' * 100}".b, mode: 0o755)

  def setup
    return if !Gem.win_platform? && system("mksquashfs", "-version", out: File::NULL, err: File::NULL)

    message = "an AppImage is written on macOS or Linux, with squashfs-tools' mksquashfs"
    ENV["FLEDGE_REQUIRE_MKSQUASHFS"] ? flunk(message) : skip(message)
  end

  def identity(icon: nil)
    Fledge::Identity.new(name: "My App", kind: "windowed", identifier: "com.example.MyApp", version: "1.0", publisher: nil,
      copyright: nil, icon:, description: nil, long_description: nil, homepage: nil, file_associations: [])
  end

  # Writes the AppImage of a folder with the app's program and desktop
  # entry, with RUNTIME in its runtime's tools folder unless +tools+ says
  # otherwise, and returns its path.
  def build(dir, identity: self.identity, tools: :runtime, **signing)
    folder = File.join(dir, "My App-x86_64-linux")
    Fledge::Entry.file("My App", "#!/bin/sh\n", mode: 0o755).write_into(folder)
    Fledge::Entry.file("com.example.MyApp.desktop", "[Desktop Entry]\n").write_into(folder)
    installer = File.join(dir, "tools")
    RUNTIME.write_into(installer)
    Fledge::AppImage.write(identity:, folder:, tools: (tools == :runtime) ? installer : tools, to: "#{folder}.AppImage", **signing)
  end

  # What unsquashfs lists in the AppImage's file system, after the
  # runtime: each path, with its mode and its link's target.
  def listing(path)
    out, status = Open3.capture2e("unsquashfs", "-o", RUNTIME.content.bytesize.to_s, "-lls", "-d", "", path)
    assert_predicate status, :success?, out
    out
  end

  def test_the_runtime_comes_first_and_the_file_system_after_it
    Dir.mktmpdir do |dir|
      path = build(dir)
      assert_equal File.join(dir, "My App-x86_64-linux.AppImage"), path

      bytes = File.binread(path)
      assert_equal RUNTIME.content, bytes.byteslice(0, RUNTIME.content.bytesize)
      assert_equal "hsqs", bytes.byteslice(RUNTIME.content.bytesize, 4)
      assert_equal 0o755, File.stat(path).mode & 0o777
      assert_match %r{^-rwxr-xr-x root/(?:root|wheel) .* /My App$}, listing(path)
    end
  end

  # AppImage's AppDir: AppRun runs the app's program, and with an icon,
  # the icon at the top under the desktop entry's Icon name, and
  # .DirIcon linked to it.
  def test_the_file_system_is_an_appdir_with_apprun_and_the_icon
    Dir.mktmpdir do |dir|
      FakeRuntime.icons(dir)
      listed = listing(build(dir, identity: identity(icon: Fledge::Icon.new(base: File.join(dir, "icon"), name: "icon"))))

      assert_match %r{ /AppRun -> My App$}, listed
      assert_match %r{ /\.DirIcon -> com\.example\.MyApp\.png$}, listed
      assert_match %r{ /com\.example\.MyApp\.png$}, listed
      assert_match %r{ /com\.example\.MyApp\.desktop$}, listed
    end
  end

  # The top icon is the 256-pixel PNG, or else the largest there is.
  def test_the_top_icon_is_the_256_pixel_one_or_else_the_largest
    Dir.mktmpdir do |dir|
      FakeRuntime.icons(dir)
      icon = Fledge::Icon.new(base: File.join(dir, "icon"), name: "icon")
      assert_equal File.binread(File.join(dir, "icon-256.png")), top_icon(dir, icon)

      [256, 512].each { |size| File.delete(File.join(dir, "icon-#{size}.png")) }
      assert_equal File.binread(File.join(dir, "icon-128.png")), top_icon(dir, icon)
    end
  end

  # The icon at the top of the AppImage built for +icon+ in +dir+, as
  # unsquashfs extracts it.
  def top_icon(dir, icon)
    image = build(dir, identity: identity(icon:))
    out = File.join(dir, "extracted")
    FileUtils.rm_rf(out)
    log, status = Open3.capture2e("unsquashfs", "-o", RUNTIME.content.bytesize.to_s, "-d", out, image, "com.example.MyApp.png")
    assert_predicate status, :success?, log
    FileUtils.rm_rf(File.join(dir, "My App-x86_64-linux"))
    File.binread(File.join(out, "com.example.MyApp.png"))
  end

  # mksquashfs refuses SOURCE_DATE_EPOCH beside -mkfs-time or -all-time
  # (squashfs-tools' mksquashfs.c, check_env_var), so with the variable
  # set the AppImage leaves the options out and takes its time from it.
  def test_an_appimage_is_written_with_source_date_epoch_set
    Dir.mktmpdir do |dir|
      listed = with_env("SOURCE_DATE_EPOCH" => "1700000000", "TZ" => "UTC") { listing(build(dir, timestamped: true)) }

      assert_match %r{^-rwxr-xr-x root/(?:root|wheel) .* 2023-11-14 22:13 /My App$}, listed
    end
  end

  # The time of the file system, in seconds since 1970.
  def filesystem_time(path)
    out, status = Open3.capture2e("unsquashfs", "-fstime", "-o", RUNTIME.content.bytesize.to_s, path)
    assert_predicate status, :success?, out
    Integer(out)
  end

  # So that the same app is the same AppImage, but with a timestamp, which
  # the file system then records.
  def test_an_appimage_is_dated_zero_unless_it_is_timestamped
    Dir.mktmpdir do |dir|
      with_env("SOURCE_DATE_EPOCH" => nil) do
        assert_equal 0, filesystem_time(build(dir))
        assert_operator filesystem_time(build(dir, timestamped: true)), :>, 0
      end
    end
  end

  def with_env(vars)
    saved = vars.keys.to_h { |key| [key, ENV.fetch(key, nil)] }
    ENV.update(vars)
    yield
  ensure
    ENV.update(saved)
  end

  def test_a_runtime_without_an_appimage_runtime_is_refused
    Dir.mktmpdir do |dir|
      [nil, dir].each do |tools|
        error = assert_raises(Fledge::Error) { build(dir, tools:) }
        assert_includes error.message, "the runtime has no tools/appimage-runtime"
      end
    end
  end
end
