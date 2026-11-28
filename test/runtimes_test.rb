# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require_relative "test_helper"
require_relative "support/loopback_server"
require "digest"
require "stringio"

class RuntimesTest < Minitest::Test
  LINUX = Fledge::Platform.find("x86_64-linux")

  def test_file_names_carry_the_version_and_platform
    assert_equal "fledge-runtime-#{Fledge::VERSION}-x86_64-linux.tar.gz", Fledge::Runtimes.file_name(LINUX)
    assert_equal "fledge-runtime-1.2.3-arm64-darwin.tar.gz",
      Fledge::Runtimes.file_name(Fledge::Platform.find("arm64-darwin"), version: "1.2.3")
  end

  def test_a_versioned_name_says_the_release_that_holds_it
    assert_equal "v0.1.0", Fledge::Runtimes.release_folder("fledge-runtime-0.1.0-x86_64-linux.tar.gz")
    assert_equal "v0.2.0.pre.1", Fledge::Runtimes.release_folder("fledge-runtime-0.2.0.pre.1-ios.tar.gz")
  end

  # The pins say which runtime a platform has, so a pin made by another
  # Fledge's release is found by what it is for.
  def test_the_pins_name_the_runtime_for_a_platform
    Dir.mktmpdir do |dir|
      pins = write_pins(dir, "fledge-runtime-9.9.9-x86_64-linux-lgpl-sources.tar.gz" => "sources",
        "fledge-runtime-9.9.9-x86_64-linux-musl.tar.gz" => "musl", "fledge-runtime-9.9.9-x86_64-linux.spdx.json" => "sbom",
        "fledge-runtime-9.9.9-x86_64-linux.tar.gz" => "linux", "fledge-runtime-9.9.9-ios.tar.gz" => "ios")
      runtimes = Fledge::Runtimes.new(env: {}, pins:)

      assert_equal "fledge-runtime-9.9.9-x86_64-linux.tar.gz", runtimes.archive_name(LINUX)
      assert_equal "fledge-runtime-9.9.9-x86_64-linux-musl.tar.gz", runtimes.archive_name(Fledge::Platform.find("x86_64-linux-musl"))
      assert_equal "fledge-runtime-9.9.9-ios.tar.gz", runtimes.archive_name(Fledge::MobilePlatform.find("ios"))
    end
  end

  def test_a_platform_the_pins_hold_no_runtime_for_has_the_name_this_version_builds
    Dir.mktmpdir do |dir|
      [write_pins(dir, "other.tar.gz" => "other"), File.join(dir, "absent")].each do |pins|
        assert_equal Fledge::Runtimes.file_name(LINUX), Fledge::Runtimes.new(env: {}, pins:).archive_name(LINUX)
      end
    end
  end

  def test_the_runtime_directory_holds_the_runtime_the_pins_name
    Dir.mktmpdir do |dir|
      name = "fledge-runtime-9.9.9-x86_64-linux.tar.gz"
      archive = File.join(dir, name)
      File.write(archive, "runtime")

      runtimes = Fledge::Runtimes.new(env: { "FLEDGE_RUNTIME_DIR" => dir }, pins: write_pins(dir, name => "runtime"))

      assert_equal archive, runtimes.archive(LINUX)
      assert_equal archive, runtimes.at_hand(LINUX)
    end
  end

  def test_the_runtime_directory_wins_and_is_the_only_place_looked
    Dir.mktmpdir do |dir|
      archive = FakeRuntime.write(dir, LINUX)
      log = StringIO.new
      runtimes = Fledge::Runtimes.new(env: { "FLEDGE_RUNTIME_DIR" => dir }, releases: "http://127.0.0.1:1", log:,
        pins: write_pins(dir, File.basename(archive) => File.binread(archive)))

      assert_equal archive, runtimes.archive(LINUX)
      assert_empty log.string, "a runtime that matches its pin is used without a word"
      error = assert_raises(Fledge::Error) { runtimes.archive(Fledge::Platform.find("aarch64-linux")) }
      assert_equal "FLEDGE_RUNTIME_DIR is #{dir}, which has no " \
        "fledge-runtime-#{Fledge::VERSION}-aarch64-linux.tar.gz", error.message
    end
  end

  # A copy of a release in FLEDGE_RUNTIME_DIR, for a build with no
  # network, is checked as a download is: a damaged or substituted copy
  # stops the build, and the message says what to do.
  def test_a_runtime_in_the_directory_that_does_not_match_its_pin_fails_the_build
    Dir.mktmpdir do |dir|
      archive = FakeRuntime.write(dir, LINUX)
      pins = write_pins(dir, File.basename(archive) => "the released runtime")
      File.binwrite(archive, File.binread(archive)[0, 100])
      log = StringIO.new
      runtimes = Fledge::Runtimes.new(env: { "FLEDGE_RUNTIME_DIR" => dir }, log:, pins:)

      [-> { runtimes.archive(LINUX) }, -> { runtimes.at_hand(LINUX) }].each do |take|
        error = assert_raises(Fledge::Error, &take)
        assert_equal "FLEDGE_RUNTIME_DIR is #{dir}, whose #{File.basename(archive)} has SHA-256 " \
          "#{Digest::SHA256.file(archive).hexdigest}, but Fledge #{Fledge::VERSION} pins " \
          "#{Digest::SHA256.hexdigest('the released runtime')} for it. Copy it again from the " \
          "v#{Fledge::VERSION} release, or, if you built it yourself (rake runtime), set " \
          "FLEDGE_RUNTIME_DIR_UNCHECKED=1 to use it unchecked.", error.message
      end
      assert_empty log.string
    end
  end

  # Fledge's own CI and its contributors build runtimes and then build
  # apps from them, at a version whose pins are the last release's. They
  # say so, and each build says that its runtime is unchecked.
  def test_a_runtime_you_built_is_used_unchecked_when_you_say_so_and_the_build_says_so
    Dir.mktmpdir do |dir|
      archive = FakeRuntime.write(dir, LINUX)
      pins = write_pins(dir, File.basename(archive) => "the released runtime")
      notice = "#{File.basename(archive)} in FLEDGE_RUNTIME_DIR (#{dir}) does not match the SHA-256 Fledge " \
        "#{Fledge::VERSION} pins for it; FLEDGE_RUNTIME_DIR_UNCHECKED is set, so it is used unchecked\n"

      ["1", "true", "yes"].each do |value|
        log = StringIO.new
        runtimes = Fledge::Runtimes.new(env: { "FLEDGE_RUNTIME_DIR" => dir, "FLEDGE_RUNTIME_DIR_UNCHECKED" => value },
          log:, pins:)
        assert_equal archive, runtimes.archive(LINUX)
        assert_equal archive, runtimes.archive(LINUX)
        assert_equal archive, runtimes.at_hand(LINUX)
        assert_equal notice, log.string, "said once, however often the build takes the runtime"
      end
      ["", "0", "f", "false", "FALSE", "n", "no"].each do |value|
        runtimes = Fledge::Runtimes.new(env: { "FLEDGE_RUNTIME_DIR" => dir, "FLEDGE_RUNTIME_DIR_UNCHECKED" => value }, pins:)
        assert_raises(Fledge::Error) { runtimes.archive(LINUX) }
      end
    end
  end

  # A Fledge between releases, or at a release commit before its pin
  # commit, pins nothing for the runtime it would take: there is nothing
  # to check against, and the build says so rather than failing.
  def test_a_runtime_in_the_directory_with_no_pin_is_used_and_the_build_says_it_is_unchecked
    Dir.mktmpdir do |dir|
      archive = FakeRuntime.write(dir, LINUX)
      notice = "Fledge #{Fledge::VERSION} pins no SHA-256 for #{File.basename(archive)}, so the one in " \
        "FLEDGE_RUNTIME_DIR (#{dir}) is used unchecked\n"

      [write_pins(dir, "other.tar.gz" => "other"), File.join(dir, "absent")].each do |pins|
        log = StringIO.new
        runtimes = Fledge::Runtimes.new(env: { "FLEDGE_RUNTIME_DIR" => dir }, log:, pins:)
        assert_equal archive, runtimes.archive(LINUX)
        assert_equal archive, runtimes.at_hand(LINUX)
        assert_equal notice, log.string
      end
    end
  end

  # fledge build --from downloads nothing: it takes a runtime only when
  # this computer has it, from FLEDGE_RUNTIME_DIR, or from the cache when
  # it matches its pin.
  def test_a_runtime_at_hand_is_one_this_computer_has_and_nothing_is_downloaded
    Dir.mktmpdir do |home|
      archive = FakeRuntime.write(home, LINUX)
      pinned = write_pins(home, File.basename(archive) => File.binread(archive))
      assert_equal archive, Fledge::Runtimes.new(env: { "FLEDGE_RUNTIME_DIR" => home }, pins: pinned).at_hand(LINUX)
      assert_nil Fledge::Runtimes.new(env: { "FLEDGE_RUNTIME_DIR" => home }, pins: pinned)
        .at_hand(Fledge::Platform.find("aarch64-linux"))

      cache = File.join(home, ".cache/fledge/runtimes")
      FileUtils.mkdir_p(cache)
      cached = FakeRuntime.write(cache, LINUX)
      pins = write_pins(home, File.basename(cached) => File.binread(cached))
      assert_equal cached, Fledge::Runtimes.new(env: { "HOME" => home }, releases: "http://127.0.0.1:1", pins:).at_hand(LINUX)

      File.write(cached, "swapped in the cache")
      assert_nil Fledge::Runtimes.new(env: { "HOME" => home }, releases: "http://127.0.0.1:1", pins:).at_hand(LINUX)
      assert_nil Fledge::Runtimes.new(env: { "HOME" => home }, pins: File.join(home, "none")).at_hand(LINUX)
    end
  end

  def test_the_cache_follows_xdg_cache_home_then_home
    assert_equal File.expand_path("/x/fledge/runtimes"),
      Fledge::Runtimes.new(env: { "XDG_CACHE_HOME" => "/x", "HOME" => "/h" }).cache
    assert_equal File.expand_path("/h/.cache/fledge/runtimes"),
      Fledge::Runtimes.new(env: { "XDG_CACHE_HOME" => "", "HOME" => "/h" }).cache
  end

  def test_a_cached_runtime_that_matches_its_pin_is_used_without_a_download
    Dir.mktmpdir do |home|
      cache = File.join(home, ".cache/fledge/runtimes")
      FileUtils.mkdir_p(cache)
      archive = FakeRuntime.write(cache, LINUX)
      pins = write_pins(home, File.basename(archive) => File.binread(archive))

      assert_equal archive, Fledge::Runtimes.new(env: { "HOME" => home }, releases: "http://127.0.0.1:1", pins:).archive(LINUX)
    end
  end

  # A cache is a folder anyone with the account can write to; what it
  # holds is trusted only as far as the pin it matches.
  def test_a_cached_runtime_that_does_not_match_its_pin_is_downloaded_again
    body = "the released runtime"
    name = Fledge::Runtimes.file_name(LINUX)
    server = LoopbackServer.new("/r/v#{Fledge::VERSION}/#{name}" => [200, {}, body])
    Dir.mktmpdir do |home|
      cached = File.join(home, ".cache/fledge/runtimes", name)
      FileUtils.mkdir_p(File.dirname(cached))
      File.write(cached, "swapped in the cache")
      log = StringIO.new
      runtimes = Fledge::Runtimes.new(env: { "HOME" => home }, releases: server.url("/r"), log:,
        pins: write_pins(home, name => body))

      assert_equal cached, runtimes.archive(LINUX)
      assert_equal body, File.binread(cached)
      assert_equal "#{cached} does not match the SHA-256 this Fledge pins for it; downloading it again\n" \
        "Downloading #{name} from #{server.url('/r')}/v#{Fledge::VERSION}\n", log.string
    end
  ensure
    server&.stop
  end

  def test_a_missing_runtime_downloads_into_the_cache_checked_against_the_gems_pins
    Dir.mktmpdir do |source|
      body = File.binread(FakeRuntime.write(source, LINUX))
      name = Fledge::Runtimes.file_name(LINUX)
      server = LoopbackServer.new("/r/v#{Fledge::VERSION}/#{name}" => [200, {}, body])
      log = StringIO.new
      Dir.mktmpdir do |home|
        pins = write_pins(home, "other.tar.gz" => "other", name => body)
        path = Fledge::Runtimes.new(env: { "HOME" => home }, releases: server.url("/r"), log:, pins:).archive(LINUX)

        assert_equal File.join(home, ".cache/fledge/runtimes", name), path
        assert_equal body, File.binread(path)
        assert_equal "Downloading #{name} from #{server.url('/r')}/v#{Fledge::VERSION}\n", log.string
        assert_equal ["/r/v#{Fledge::VERSION}/#{name}"], server.requests
      end
    ensure
      server&.stop
    end
  end

  # The release's own SHA256SUMS would vouch for a replaced asset if it
  # were replaced too; the gem's pins were fixed when the gem was.
  def test_a_release_whose_assets_and_sums_were_both_replaced_fails
    name = Fledge::Runtimes.file_name(LINUX)
    tampered = "tampered"
    server = LoopbackServer.new("/r/v#{Fledge::VERSION}/SHA256SUMS" => [200, {}, "#{Digest::SHA256.hexdigest(tampered)}  #{name}\n"],
      "/r/v#{Fledge::VERSION}/#{name}" => [200, {}, tampered])
    Dir.mktmpdir do |home|
      runtimes = Fledge::Runtimes.new(env: { "HOME" => home }, releases: server.url("/r"),
        pins: write_pins(home, name => "the released runtime"))

      error = assert_raises(Fledge::Error) { runtimes.archive(LINUX) }
      assert_includes error.message, "has SHA-256 #{Digest::SHA256.hexdigest(tampered)}"
      refute_path_exists File.join(home, ".cache/fledge/runtimes", name)
    end
  ensure
    server&.stop
  end

  # FLEDGE_RUNTIME_MIRROR replaces the releases' download base, as
  # UV_PYTHON_INSTALL_MIRROR replaces python-build-standalone's: the same
  # tag folder and file names, checked against the same pins.
  def test_a_mirror_replaces_the_release_and_its_downloads_are_checked_against_the_pins
    body = "the released runtime"
    name = Fledge::Runtimes.file_name(LINUX)
    mirror = LoopbackServer.new("/fledge/v#{Fledge::VERSION}/#{name}" => [200, {}, body])
    release = LoopbackServer.new("/r/v#{Fledge::VERSION}/#{name}" => [200, {}, body])
    Dir.mktmpdir do |home|
      log = StringIO.new
      runtimes = Fledge::Runtimes.new(env: { "HOME" => home, "FLEDGE_RUNTIME_MIRROR" => "#{mirror.url('/fledge')}/" },
        releases: release.url("/r"), log:, pins: write_pins(home, name => body))

      path = runtimes.archive(LINUX)
      assert_equal File.join(home, ".cache/fledge/runtimes", name), path
      assert_equal body, File.binread(path)
      assert_equal path, runtimes.archive(LINUX)
      assert_equal "Downloading #{name} from #{mirror.url('/fledge')}/v#{Fledge::VERSION}\n", log.string
      assert_equal ["/fledge/v#{Fledge::VERSION}/#{name}"], mirror.requests
      assert_empty release.requests
    end
  ensure
    mirror&.stop
    release&.stop
  end

  # The release a runtime downloads from is the one its name says, which
  # is the pins' release, not necessarily this Fledge's version.
  def test_a_runtime_downloads_from_the_release_its_name_says
    body = "the released runtime"
    name = "fledge-runtime-9.9.9-x86_64-linux.tar.gz"
    release = LoopbackServer.new("/r/v9.9.9/#{name}" => [200, {}, body])
    mirror = LoopbackServer.new("/m/v9.9.9/#{name}" => [200, {}, body])
    [[release, {}, "/r/v9.9.9/#{name}", release.url("/r")], [mirror, { "FLEDGE_RUNTIME_MIRROR" => mirror.url("/m") }, "/m/v9.9.9/#{name}", mirror.url("/m")]].each do |server, env, path, base|
      Dir.mktmpdir do |home|
        log = StringIO.new
        runtimes = Fledge::Runtimes.new(env: env.merge("HOME" => home), releases: release.url("/r"), log:,
          pins: write_pins(home, name => body))

        assert_equal File.join(home, ".cache/fledge/runtimes", name), runtimes.archive(LINUX)
        assert_equal "Downloading #{name} from #{base}/v9.9.9\n", log.string
        assert_equal [path], server.requests
      end
    end
  ensure
    release&.stop
    mirror&.stop
  end

  # The pins make any host safe to download from; they also make a host
  # that serves other bytes plain to see.
  def test_a_mirror_that_serves_other_bytes_is_refused_naming_it_and_both_sha256s
    name = Fledge::Runtimes.file_name(LINUX)
    tampered = "tampered"
    mirror = LoopbackServer.new("/v#{Fledge::VERSION}/#{name}" => [200, {}, tampered])
    Dir.mktmpdir do |home|
      runtimes = Fledge::Runtimes.new(env: { "HOME" => home, "FLEDGE_RUNTIME_MIRROR" => mirror.url("") },
        releases: "http://127.0.0.1:1", pins: write_pins(home, name => "the released runtime"))

      error = assert_raises(Fledge::Error) { runtimes.archive(LINUX) }
      assert_equal "FLEDGE_RUNTIME_MIRROR is #{mirror.url('')}, whose #{name} has SHA-256 " \
        "#{Digest::SHA256.hexdigest(tampered)}, but Fledge #{Fledge::VERSION} pins " \
        "#{Digest::SHA256.hexdigest('the released runtime')} for it. The mirror does not hold the file this " \
        "Fledge released; nothing was saved.", error.message
      refute_path_exists File.join(home, ".cache/fledge/runtimes", name)
    end
  ensure
    mirror&.stop
  end

  # A mirror is chosen on purpose, often because the release's host is
  # not to be reached; a file it lacks fails rather than quietly coming
  # from the release, as uv and rustup do with theirs.
  def test_a_mirror_without_the_file_fails_and_does_not_fall_back_to_the_release
    body = "the released runtime"
    name = Fledge::Runtimes.file_name(LINUX)
    mirror = LoopbackServer.new
    release = LoopbackServer.new("/r/v#{Fledge::VERSION}/#{name}" => [200, {}, body])
    Dir.mktmpdir do |home|
      runtimes = Fledge::Runtimes.new(env: { "HOME" => home, "FLEDGE_RUNTIME_MIRROR" => mirror.url("/m") },
        releases: release.url("/r"), pins: write_pins(home, name => body))

      error = assert_raises(Fledge::Error) { runtimes.archive(LINUX) }
      assert_equal "FLEDGE_RUNTIME_MIRROR is #{mirror.url('/m')}: could not download " \
        "#{mirror.url("/m/v#{Fledge::VERSION}/#{name}")}: 404 X", error.message
      assert_empty release.requests
    end
  ensure
    mirror&.stop
    release&.stop
  end

  # GitHub's release downloads answer 5xx now and then and pass a moment
  # later.
  def test_a_release_that_fails_for_a_moment_is_asked_again_and_the_log_says_so
    body = "the released runtime"
    name = Fledge::Runtimes.file_name(LINUX)
    answers = [[502, {}, "Bad Gateway"], [200, {}, body]]
    server = LoopbackServer.new("/r/v#{Fledge::VERSION}/#{name}" => -> { answers.shift })
    Dir.mktmpdir do |home|
      log = StringIO.new
      runtimes = Fledge::Runtimes.new(env: { "HOME" => home }, releases: server.url("/r"), log:,
        pins: write_pins(home, name => body), waits: [0, 0])

      assert_equal body, File.binread(runtimes.archive(LINUX))
      assert_equal "Downloading #{name} from #{server.url('/r')}/v#{Fledge::VERSION}\n" \
        "could not download #{server.url("/r/v#{Fledge::VERSION}/#{name}")}: 502 X; trying again in 0 seconds (2 of 3)\n", log.string
      assert_equal ["/r/v#{Fledge::VERSION}/#{name}"] * 2, server.requests
    end
  ensure
    server&.stop
  end

  # A mirror is asked again as the release is, and still not passed over
  # when it keeps failing.
  def test_a_mirror_that_keeps_failing_is_asked_again_and_then_fails_without_the_release
    body = "the released runtime"
    name = Fledge::Runtimes.file_name(LINUX)
    mirror = LoopbackServer.new("/v#{Fledge::VERSION}/#{name}" => [503, {}, "down"])
    release = LoopbackServer.new("/r/v#{Fledge::VERSION}/#{name}" => [200, {}, body])
    Dir.mktmpdir do |home|
      runtimes = Fledge::Runtimes.new(env: { "HOME" => home, "FLEDGE_RUNTIME_MIRROR" => mirror.url("") },
        releases: release.url("/r"), pins: write_pins(home, name => body), waits: [0, 0])

      error = assert_raises(Fledge::Error) { runtimes.archive(LINUX) }
      assert_equal "FLEDGE_RUNTIME_MIRROR is #{mirror.url('')}: could not download " \
        "#{mirror.url("/v#{Fledge::VERSION}/#{name}")}: 503 X", error.message
      assert_equal 3, mirror.requests.size
      assert_empty release.requests
    end
  ensure
    mirror&.stop
    release&.stop
  end

  def test_the_runtime_directory_wins_over_a_mirror
    Dir.mktmpdir do |dir|
      archive = FakeRuntime.write(dir, LINUX)
      runtimes = Fledge::Runtimes.new(env: { "FLEDGE_RUNTIME_DIR" => dir, "FLEDGE_RUNTIME_MIRROR" => "http://127.0.0.1:1" },
        pins: write_pins(dir, File.basename(archive) => File.binread(archive)))

      assert_equal archive, runtimes.archive(LINUX)
    end
  end

  def test_a_runtime_this_fledge_does_not_pin_fails_without_a_download
    Dir.mktmpdir do |home|
      [write_pins(home, "other.tar.gz" => "other"), File.join(home, "absent")].each do |pins|
        runtimes = Fledge::Runtimes.new(env: { "HOME" => home }, releases: "http://127.0.0.1:1", pins:)

        error = assert_raises(Fledge::Error) { runtimes.archive(LINUX) }
        assert_equal "Fledge #{Fledge::VERSION} pins no SHA-256 for #{Fledge::Runtimes.file_name(LINUX)}, " \
          "so it is not a released Fledge and has no runtimes to download. Install Fledge from a release " \
          "tag, or set FLEDGE_RUNTIME_DIR to a folder of runtimes you built (rake runtime).", error.message
      end
    end
  end

  # The pins the gem ships are SHA256SUMS lines, as sha256sum -c reads
  # them, for one version's release assets.
  def test_the_shipped_pins_are_one_releases_sha256sums
    lines = File.readlines(Fledge::Runtimes::PINS, chomp: true)
    versions = lines.map do |line|
      assert_match(/\A\h{64}  fledge-runtime-\S+\z/, line)
      line[/fledge-runtime-(\d+\.\d+\.\d+(?:\.pre\.\d+)?)-/, 1]
    end

    refute_empty lines
    assert_equal 1, versions.uniq.size, "the pins are for one version"
    names = lines.map { |line| line.split("  ", 2).last }
    assert_equal names.sort, names
  end

  private def write_pins(dir, bodies)
    path = File.join(dir, "SHA256SUMS")
    File.write(path, bodies.map { |name, body| "#{Digest::SHA256.hexdigest(body)}  #{name}\n" }.join)
    path
  end
end
