# frozen_string_literal: true

require_relative "../test_helper"
require "fileutils"
require "open3"
require "tmpdir"

# .github/scripts/alpine-packages.sh, run as a subprocess against the real
# runtime/sources.yml with an apk that writes down what it was asked to
# add.
class AlpinePackagesScriptTest < Minitest::Test
  SCRIPT = File.expand_path("../../.github/scripts/alpine-packages.sh", __dir__)

  PINS = YAML.safe_load_file(File.expand_path("../../runtime/sources.yml", __dir__)).fetch("alpine-packages")

  FAKE_APK = <<~SH
    #!/bin/sh
    echo "$@" >"DIR/apk.args"
  SH

  # The arguments the script gives apk for +role+.
  def asked(role)
    Dir.mktmpdir("alpine-packages") do |dir|
      File.write(File.join(dir, "apk"), FAKE_APK.sub("DIR", dir), perm: 0o755)
      _out, err, status = Open3.capture3({ "PATH" => "#{dir}:#{ENV.fetch('PATH')}" }, "sh", SCRIPT, role)
      assert_predicate status, :success?, err
      File.read(File.join(dir, "apk.args")).split
    end
  end

  def test_each_role_installs_each_package_as_name_tilde_its_upstream_version
    %w[runtime appimage tests].each { |role| assert_pinned(asked(role)) }
  end

  # What builds a musl runtime: the compiler, and the tools the build and
  # its license audit run.
  def test_the_runtime_role_installs_a_c_toolchain_binutils_tar_and_python
    assert_equal %w[build-base gcc musl-dev binutils tar python3], asked("runtime").drop(2).map { |package| package.split("~").first }
  end

  # The tests of a musl runtime link GMP in the phone tests, and run the
  # typelib test against GDK-PixBuf's typelib.
  def test_the_tests_role_installs_gmps_headers_and_gdk_pixbufs_development_files
    names = asked("tests").drop(2).map { |package| package.split("~").first }

    assert_includes names, "gmp-dev"
    assert_includes names, "gdk-pixbuf-dev"
  end

  # ruby/spec's examples of Time in named time zones read the zone files
  # that Alpine's image lacks.
  def test_the_tests_role_installs_the_time_zone_files
    assert_includes asked("tests").drop(2).map { |package| package.split("~").first }, "tzdata"
  end

  def assert_pinned(args)
    assert_equal %w[add --no-cache], args.first(2)
    packages = args.drop(2)
    refute_empty packages
    packages.each do |package|
      name, upstream = package.split("~", 2)

      assert upstream, "#{package} has no ~"
      assert_equal PINS.fetch(name).sub(/-r\d+\z/, ""), upstream, name
    end
  end

  def test_a_version_with_a_dash_of_its_own_keeps_it
    Dir.mktmpdir("alpine-packages-sources") do |dir|
      FileUtils.mkdir_p(File.join(dir, ".github/scripts"))
      FileUtils.mkdir_p(File.join(dir, "runtime"))
      FileUtils.cp(SCRIPT, File.join(dir, ".github/scripts/alpine-packages.sh"))
      names = %w[build-base gcc musl-dev make linux-headers binutils tar xz meson samurai zstd-dev zstd-static mimalloc2-dev]
      versions = names.to_h { |name| [name, "1.0-r0"] }.merge("meson" => "1.11.1-rc1-r10")
      File.write(File.join(dir, "runtime/sources.yml"), { "alpine-packages" => versions }.to_yaml)
      File.write(File.join(dir, "apk"), FAKE_APK.sub("DIR", dir), perm: 0o755)
      _out, err, status = Open3.capture3({ "PATH" => "#{dir}:#{ENV.fetch('PATH')}" }, "sh", File.join(dir, ".github/scripts/alpine-packages.sh"), "appimage")

      assert_predicate status, :success?, err
      assert_includes File.read(File.join(dir, "apk.args")).split, "meson~1.11.1-rc1"
    end
  end
end
