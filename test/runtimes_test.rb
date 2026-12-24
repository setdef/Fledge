# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/loopback_server"
require "digest"
require "stringio"

class RuntimesTest < Minitest::Test
  LINUX = Fledge::Platform.find("x86_64-linux")
  RELEASE = "/r/v#{Fledge::VERSION}".freeze
  UPGRADE = "Upgrade Fledge: its releases are listed at https://github.com/setdef/Fledge/releases. To build on runtimes you built " \
    "yourself (rake runtime), set FLEDGE_RUNTIME_DIR to a folder of them and FLEDGE_RUNTIME_DIR_UNCHECKED=1."

  def test_file_names_carry_the_version_and_platform
    assert_equal "fledge-runtime-#{Fledge::VERSION}-x86_64-linux.tar.gz", Fledge::Runtimes.file_name(LINUX)
    assert_equal "fledge-runtime-1.2.3-arm64-darwin.tar.gz",
      Fledge::Runtimes.file_name(Fledge::Platform.find("arm64-darwin"), version: "1.2.3")
  end

  # ADR 111: a platform's opt-in runtime is published beside its
  # default runtime, under a name of its own.
  def test_a_opt_in_runtime_is_named_for_its_platform_and_marked_opt_in
    assert_equal "fledge-runtime-#{Fledge::VERSION}-x86_64-linux-optin.tar.gz", Fledge::Runtimes.file_name(LINUX, opt_in: true)
    assert_equal "fledge-runtime-1.2.3-x64-mingw-ucrt-optin.tar.gz",
      Fledge::Runtimes.file_name(Fledge::Platform.find("x64-mingw-ucrt"), version: "1.2.3", opt_in: true)
  end

  def test_a_kit_is_named_as_its_runtime_is
    assert_equal "fledge-kit-#{Fledge::VERSION}-x86_64-linux.tar.gz", Fledge::Runtimes.kit_name(LINUX)
    assert_equal "fledge-kit-1.2.3-x64-mingw-ucrt-optin.tar.gz",
      Fledge::Runtimes.kit_name(Fledge::Platform.find("x64-mingw-ucrt"), version: "1.2.3", opt_in: true)
  end

  # A finder asked for opt-in runtimes takes each platform's opt-in
  # runtime, checked as any other, and never the default one beside it.
  def test_a_finder_for_opt_in_runtimes_takes_only_the_opt_in_runtime
    Dir.mktmpdir do |dir|
      default = FakeRuntime.write(dir, LINUX)
      opt_in_file = File.join(dir, Fledge::Runtimes.file_name(LINUX, opt_in: true))
      FileUtils.cp(default, opt_in_file)
      File.binwrite(opt_in_file, "#{File.binread(opt_in_file)}copyleft")
      sums = write_sums(dir, File.basename(default) => File.binread(default), File.basename(opt_in_file) => File.binread(opt_in_file))
      runtimes = Fledge::Runtimes.new(folder: dir, sums:, opt_in: true)

      assert_equal opt_in_file, runtimes.archive(LINUX)
      assert_equal opt_in_file, runtimes.at_hand(LINUX)
      File.delete(opt_in_file)
      error = assert_raises(Fledge::Error) { Fledge::Runtimes.new(folder: dir, sums:, opt_in: true).archive(LINUX) }
      assert_equal "FLEDGE_RUNTIME_DIR is #{dir}, which has no #{File.basename(opt_in_file)}", error.message
      assert_nil Fledge::Runtimes.new(folder: dir, sums:, opt_in: true).at_hand(LINUX)
    end
  end

  # A finder made from another takes its settings, and the runtimes it
  # is told to take.
  def test_a_finder_made_from_another_takes_the_runtimes_it_is_told_to
    Dir.mktmpdir do |dir|
      default = FakeRuntime.write(dir, LINUX)
      copyleft = File.join(dir, Fledge::Runtimes.file_name(LINUX, opt_in: true))
      File.binwrite(copyleft, "#{File.binread(default)}copyleft")
      sums = write_sums(dir, File.basename(default) => File.binread(default), File.basename(copyleft) => File.binread(copyleft))
      runtimes = Fledge::Runtimes.new(folder: dir, sums:)

      assert_equal [copyleft, default], [runtimes.with(opt_in: true).at_hand(LINUX), runtimes.with(opt_in: true).with(opt_in: false).at_hand(LINUX)]
    end
  end

  # A release with no opt-in runtime for a platform builds nothing for
  # a project that asks for one: the default runtime differs from it.
  def test_a_platform_the_release_has_no_opt_in_runtime_for_fails_without_a_download
    server = LoopbackServer.new
    Dir.mktmpdir do |home|
      default = Fledge::Runtimes.file_name(LINUX)
      runtimes = Fledge::Runtimes.new(cache_home: File.join(home, ".cache"), releases: server.url("/r"), opt_in: true,
        sums: write_sums(home, default => "the default runtime"))

      error = assert_raises(Fledge::Error) { runtimes.archive(LINUX) }
      assert_equal "The v#{Fledge::VERSION} release's SHA256SUMS lists no #{Fledge::Runtimes.file_name(LINUX, opt_in: true)}, " \
        "so Fledge #{Fledge::VERSION} has no opt-in runtime for x86_64-linux to download, and builds on no other " \
        "runtime in its place. To build on its default runtime, take accept-additional-license-obligations out of fledge.kdl.", error.message
      assert_empty server.requests
    end
  ensure
    server&.stop
  end

  def test_the_runtime_directory_wins_and_is_the_only_place_looked
    Dir.mktmpdir do |dir|
      archive = FakeRuntime.write(dir, LINUX)
      log = StringIO.new
      runtimes = Fledge::Runtimes.new(folder: dir, releases: "http://127.0.0.1:1", log:,
        sums: write_sums(dir, File.basename(archive) => File.binread(archive)))

      assert_equal archive, runtimes.archive(LINUX)
      assert_equal archive, runtimes.at_hand(LINUX)
      assert_empty log.string, "a runtime that matches the release's SHA256SUMS is used without a word"
      error = assert_raises(Fledge::Error) { runtimes.archive(Fledge::Platform.find("aarch64-linux")) }
      assert_equal "FLEDGE_RUNTIME_DIR is #{dir}, which has no " \
        "fledge-runtime-#{Fledge::VERSION}-aarch64-linux.tar.gz", error.message
    end
  end

  # A copy of a release in FLEDGE_RUNTIME_DIR, for a build with no
  # network, is checked as a download is: a damaged or substituted copy
  # stops the build, and the message says what to do.
  def test_a_runtime_in_the_directory_that_does_not_match_the_release_fails_the_build
    Dir.mktmpdir do |dir|
      archive = FakeRuntime.write(dir, LINUX)
      sums = write_sums(dir, File.basename(archive) => "the released runtime")
      log = StringIO.new
      runtimes = Fledge::Runtimes.new(folder: dir, log:, sums:)

      [-> { runtimes.archive(LINUX) }, -> { runtimes.at_hand(LINUX) }].each do |take|
        error = assert_raises(Fledge::Error, &take)
        assert_equal "FLEDGE_RUNTIME_DIR is #{dir}, whose #{File.basename(archive)} has SHA-256 " \
          "#{Digest::SHA256.file(archive).hexdigest}, but the v#{Fledge::VERSION} release's SHA256SUMS lists " \
          "#{Digest::SHA256.hexdigest('the released runtime')} for it. Copy it again from the " \
          "v#{Fledge::VERSION} release, or, if you built it yourself (rake runtime), set " \
          "FLEDGE_RUNTIME_DIR_UNCHECKED=1 to use it unchecked.", error.message
      end
      assert_empty log.string
    end
  end

  # Fledge's own CI and its contributors build runtimes and then build
  # apps from them, at a version that may have no release yet. They say
  # so, nothing is asked of GitHub, and each build says that its runtime
  # is unchecked.
  def test_a_runtime_you_built_is_used_unchecked_when_you_say_so_and_the_build_says_so
    Dir.mktmpdir do |dir|
      archive = FakeRuntime.write(dir, LINUX)
      notice = "#{File.basename(archive)} in FLEDGE_RUNTIME_DIR (#{dir}) is used unchecked, " \
        "since FLEDGE_RUNTIME_DIR_UNCHECKED is set\n"
      release = LoopbackServer.new

      log = StringIO.new
      runtimes = Fledge::Runtimes.new(folder: dir, unchecked: true, releases: release.url("/r"), log:)
      assert_equal archive, runtimes.archive(LINUX)
      assert_equal archive, runtimes.archive(LINUX)
      assert_equal archive, runtimes.at_hand(LINUX)
      assert_equal notice, log.string, "said once, however often the build takes the runtime"
      assert_empty release.requests
      runtimes = Fledge::Runtimes.new(folder: dir, sums: write_sums(dir, File.basename(archive) => "the released runtime"))
      assert_raises(Fledge::Error) { runtimes.archive(LINUX) }
    ensure
      release&.stop
    end
  end

  # fledge build --from downloads nothing, the release's SHA256SUMS
  # included: it takes a runtime only when this computer has it and can
  # check it, from FLEDGE_RUNTIME_DIR or the cache.
  def test_a_runtime_at_hand_is_one_this_computer_has_and_nothing_is_downloaded
    release = LoopbackServer.new
    Dir.mktmpdir do |home|
      cache = File.join(home, ".cache/fledge/runtimes")
      FileUtils.mkdir_p(cache)
      cached = FakeRuntime.write(cache, LINUX)
      cache_home = File.join(home, ".cache")

      assert_nil Fledge::Runtimes.new(cache_home:, releases: release.url("/r")).at_hand(LINUX), "no SHA256SUMS in the cache"
      write_cached_sums(home, File.basename(cached) => File.binread(cached))
      assert_equal cached, Fledge::Runtimes.new(cache_home:, releases: release.url("/r")).at_hand(LINUX)
      assert_nil Fledge::Runtimes.new(cache_home:, releases: release.url("/r")).at_hand(Fledge::Platform.find("aarch64-linux"))

      File.write(cached, "swapped in the cache")
      assert_nil Fledge::Runtimes.new(cache_home:, releases: release.url("/r")).at_hand(LINUX)
      assert_empty release.requests
    end
  ensure
    release&.stop
  end

  def test_a_runtime_in_the_directory_is_not_at_hand_unchecked_when_the_release_was_never_read
    release = LoopbackServer.new
    Dir.mktmpdir do |dir|
      archive = FakeRuntime.write(dir, LINUX)
      runtimes = Fledge::Runtimes.new(folder: dir, cache_home: File.join(dir, ".cache"), releases: release.url("/r"))

      error = assert_raises(Fledge::Error) { runtimes.at_hand(LINUX) }
      assert_equal "FLEDGE_RUNTIME_DIR is #{dir}: #{File.basename(archive)} can't be checked without the " \
        "v#{Fledge::VERSION} release's SHA256SUMS, which fledge build --from doesn't download. Build once without " \
        "--from, or set FLEDGE_RUNTIME_DIR_UNCHECKED=1 to use it unchecked.", error.message
      assert_empty release.requests
    end
  ensure
    release&.stop
  end

  def test_the_cache_is_in_the_cache_home_or_dot_cache_at_home
    assert_equal File.expand_path("/x/fledge/runtimes"), Fledge::Runtimes.new(cache_home: "/x").cache
    home = File.expand_path(File.join(Dir.home, ".cache/fledge/runtimes"))
    assert_equal [home, home], [Fledge::Runtimes.new.cache, Fledge::Runtimes.new(cache_home: "").cache]
  end

  # A build with the runtime and the release's SHA256SUMS in its cache
  # needs no network.
  def test_a_cached_runtime_that_matches_the_cached_release_sums_is_used_without_a_request
    release = LoopbackServer.new
    Dir.mktmpdir do |home|
      cache = File.join(home, ".cache/fledge/runtimes")
      FileUtils.mkdir_p(cache)
      archive = FakeRuntime.write(cache, LINUX)
      write_cached_sums(home, File.basename(archive) => File.binread(archive))

      assert_equal archive, Fledge::Runtimes.new(cache_home: File.join(home, ".cache"), releases: release.url("/r")).archive(LINUX)
      assert_empty release.requests
    end
  ensure
    release&.stop
  end

  # A cache is a folder anyone with the account can write to; what it
  # holds is trusted only as far as the release's SHA256SUMS vouches.
  def test_a_cached_runtime_that_does_not_match_the_release_is_downloaded_again
    body = "the released runtime"
    name = Fledge::Runtimes.file_name(LINUX)
    server = LoopbackServer.new("#{RELEASE}/#{name}" => [200, {}, body])
    Dir.mktmpdir do |home|
      cached = File.join(home, ".cache/fledge/runtimes", name)
      FileUtils.mkdir_p(File.dirname(cached))
      File.write(cached, "swapped in the cache")
      write_cached_sums(home, name => body)
      log = StringIO.new
      runtimes = Fledge::Runtimes.new(cache_home: File.join(home, ".cache"), releases: server.url("/r"), log:)

      assert_equal cached, runtimes.archive(LINUX)
      assert_equal body, File.binread(cached)
      assert_equal "#{cached} does not match the v#{Fledge::VERSION} release's SHA256SUMS; downloading it again\n" \
        "Downloading #{name} from #{server.url(RELEASE)}\n", log.string
    end
  ensure
    server&.stop
  end

  # The release names the runtime this Fledge takes and vouches for its
  # bytes: its SHA256SUMS, read from GitHub once, and kept in the cache
  # beside the runtimes, so later builds read it there.
  def test_a_missing_runtime_downloads_into_the_cache_checked_against_the_releases_sums
    Dir.mktmpdir do |source|
      body = File.binread(FakeRuntime.write(source, LINUX))
      name = Fledge::Runtimes.file_name(LINUX)
      sums = sums_text("other.tar.gz" => "other", name => body)
      server = LoopbackServer.new("#{RELEASE}/SHA256SUMS" => [200, {}, sums], "#{RELEASE}/#{name}" => [200, {}, body])
      log = StringIO.new
      Dir.mktmpdir do |home|
        path = Fledge::Runtimes.new(cache_home: File.join(home, ".cache"), releases: server.url("/r"), log:).archive(LINUX)

        assert_equal File.join(home, ".cache/fledge/runtimes", name), path
        assert_equal body, File.binread(path)
        assert_equal "Downloading SHA256SUMS from #{server.url(RELEASE)}\nDownloading #{name} from #{server.url(RELEASE)}\n", log.string
        assert_equal ["#{RELEASE}/SHA256SUMS", "#{RELEASE}/#{name}"], server.requests
        assert_equal sums, File.read(File.join(home, ".cache/fledge/runtimes/v#{Fledge::VERSION}/SHA256SUMS"))

        assert_equal path, Fledge::Runtimes.new(cache_home: File.join(home, ".cache"), releases: server.url("/r")).archive(LINUX)
        assert_equal 2, server.requests.size, "the next build reads both from the cache"
      end
    ensure
      server&.stop
    end
  end

  # FLEDGE_RUNTIME_MIRROR replaces where the runtime's bytes come from,
  # as UV_PYTHON_INSTALL_MIRROR replaces python-build-standalone's: the
  # same tag folder and file names. What they must be still comes from
  # the release on GitHub.
  def test_a_mirror_serves_the_runtime_and_the_release_on_github_vouches_for_it
    body = "the released runtime"
    name = Fledge::Runtimes.file_name(LINUX)
    mirror = LoopbackServer.new("/fledge/v#{Fledge::VERSION}/#{name}" => [200, {}, body])
    release = LoopbackServer.new("#{RELEASE}/SHA256SUMS" => [200, {}, sums_text(name => body)])
    Dir.mktmpdir do |home|
      log = StringIO.new
      runtimes = Fledge::Runtimes.new(cache_home: File.join(home, ".cache"), mirror: "#{mirror.url('/fledge')}/",
        releases: release.url("/r"), log:)

      path = runtimes.archive(LINUX)
      assert_equal File.join(home, ".cache/fledge/runtimes", name), path
      assert_equal body, File.binread(path)
      assert_equal path, runtimes.archive(LINUX)
      assert_equal "Downloading SHA256SUMS from #{release.url(RELEASE)}\n" \
        "Downloading #{name} from #{mirror.url('/fledge')}/v#{Fledge::VERSION}\n", log.string
      assert_equal ["/fledge/v#{Fledge::VERSION}/#{name}"], mirror.requests
      assert_equal ["#{RELEASE}/SHA256SUMS"], release.requests
    end
  ensure
    mirror&.stop
    release&.stop
  end

  # The release's SHA256SUMS makes any host safe to download from; it
  # also makes a host that serves other bytes plain to see.
  def test_a_mirror_that_serves_other_bytes_is_refused_naming_it_and_both_sha256s
    name = Fledge::Runtimes.file_name(LINUX)
    tampered = "tampered"
    mirror = LoopbackServer.new("/v#{Fledge::VERSION}/#{name}" => [200, {}, tampered])
    Dir.mktmpdir do |home|
      runtimes = Fledge::Runtimes.new(cache_home: File.join(home, ".cache"), mirror: mirror.url(""),
        releases: "http://127.0.0.1:1", sums: write_sums(home, name => "the released runtime"))

      error = assert_raises(Fledge::Error) { runtimes.archive(LINUX) }
      assert_equal "FLEDGE_RUNTIME_MIRROR is #{mirror.url('')}, whose #{name} has SHA-256 " \
        "#{Digest::SHA256.hexdigest(tampered)}, but the v#{Fledge::VERSION} release's SHA256SUMS lists " \
        "#{Digest::SHA256.hexdigest('the released runtime')} for it. The mirror does not hold the file this " \
        "Fledge released; nothing was saved.", error.message
      refute_path_exists File.join(home, ".cache/fledge/runtimes", name)
    end
  ensure
    mirror&.stop
  end

  # A mirror is chosen on purpose, often because the release's host is
  # slow or far; a runtime it lacks fails rather than quietly coming from
  # the release, as uv and rustup do with theirs.
  def test_a_mirror_without_the_file_fails_and_does_not_fall_back_to_the_release
    body = "the released runtime"
    name = Fledge::Runtimes.file_name(LINUX)
    mirror = LoopbackServer.new
    release = LoopbackServer.new("#{RELEASE}/#{name}" => [200, {}, body])
    Dir.mktmpdir do |home|
      runtimes = Fledge::Runtimes.new(cache_home: File.join(home, ".cache"), mirror: mirror.url("/m"),
        releases: release.url("/r"), sums: write_sums(home, name => body))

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
    sums = [[502, {}, "Bad Gateway"], [200, {}, sums_text(name => body)]]
    runtime = [[502, {}, "Bad Gateway"], [200, {}, body]]
    server = LoopbackServer.new("#{RELEASE}/SHA256SUMS" => -> { sums.shift }, "#{RELEASE}/#{name}" => -> { runtime.shift })
    Dir.mktmpdir do |home|
      log = StringIO.new
      runtimes = Fledge::Runtimes.new(cache_home: File.join(home, ".cache"), releases: server.url("/r"), log:, waits: [0, 0])

      assert_equal body, File.binread(runtimes.archive(LINUX))
      assert_equal "Downloading SHA256SUMS from #{server.url(RELEASE)}\n" \
        "could not download #{server.url("#{RELEASE}/SHA256SUMS")}: 502 X; trying again in 0 seconds (2 of 3)\n" \
        "Downloading #{name} from #{server.url(RELEASE)}\n" \
        "could not download #{server.url("#{RELEASE}/#{name}")}: 502 X; trying again in 0 seconds (2 of 3)\n", log.string
      assert_equal (["#{RELEASE}/SHA256SUMS"] * 2) + (["#{RELEASE}/#{name}"] * 2), server.requests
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
    release = LoopbackServer.new("#{RELEASE}/#{name}" => [200, {}, body])
    Dir.mktmpdir do |home|
      runtimes = Fledge::Runtimes.new(cache_home: File.join(home, ".cache"), mirror: mirror.url(""),
        releases: release.url("/r"), sums: write_sums(home, name => body), waits: [0, 0])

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
      runtimes = Fledge::Runtimes.new(folder: dir, mirror: "http://127.0.0.1:1",
        sums: write_sums(dir, File.basename(archive) => File.binread(archive)))

      assert_equal archive, runtimes.archive(LINUX)
    end
  end

  # A Fledge whose version has no release, as one installed from a commit
  # between releases, has nothing to download and nothing to check a
  # runtime against.
  def test_a_fledge_with_no_release_fails_without_downloading_a_runtime
    server = LoopbackServer.new
    Dir.mktmpdir do |home|
      [nil, home].each do |folder|
        FakeRuntime.write(home, LINUX)
        runtimes = Fledge::Runtimes.new(folder:, cache_home: File.join(home, ".cache"), releases: server.url("/r"))

        error = assert_raises(Fledge::Error) { runtimes.archive(LINUX) }
        assert_equal "could not download #{server.url("#{RELEASE}/SHA256SUMS")}: 404 X. Fledge #{Fledge::VERSION}'s SHA256SUMS " \
          "is no longer available there. #{UPGRADE}", error.message
      end
      assert_equal ["#{RELEASE}/SHA256SUMS"] * 2, server.requests
      refute_path_exists File.join(home, ".cache/fledge/runtimes/v#{Fledge::VERSION}/SHA256SUMS")
    end
  ensure
    server&.stop
  end

  # A release, or a runtime in it, may be withdrawn, for a license
  # among other reasons: each answer that says the file is gone
  # recommends an upgrade, for a default runtime and an opt-in one.
  def test_a_runtime_the_release_no_longer_has_recommends_an_upgrade
    [404, 410, 451].product([false, true]).each do |status, opt_in|
      name = Fledge::Runtimes.file_name(LINUX, opt_in:)
      server = LoopbackServer.new("#{RELEASE}/#{name}" => [status, {}, "gone"])
      Dir.mktmpdir do |home|
        runtimes = Fledge::Runtimes.new(cache_home: File.join(home, ".cache"), releases: server.url("/r"), sums: write_sums(home, name => "the runtime"), opt_in:)

        error = assert_raises(Fledge::Error) { runtimes.archive(LINUX) }
        assert_equal "could not download #{server.url("#{RELEASE}/#{name}")}: #{status} X. Fledge #{Fledge::VERSION}'s #{name} " \
          "is no longer available there. #{UPGRADE}", error.message
      ensure
        server.stop
      end
    end
  end

  # An answer that says nothing about the version, or a mirror that lacks
  # the file, is no reason to upgrade.
  def test_a_failure_that_says_nothing_about_the_version_recommends_no_upgrade
    name = Fledge::Runtimes.file_name(LINUX)
    [[403, "Forbidden"], [500, "Internal Server Error"]].each do |status, _|
      server = LoopbackServer.new("#{RELEASE}/#{name}" => [status, {}, "no"])
      Dir.mktmpdir do |home|
        runtimes = Fledge::Runtimes.new(cache_home: File.join(home, ".cache"), releases: server.url("/r"), sums: write_sums(home, name => "the runtime"), waits: [])

        error = assert_raises(Fledge::Error) { runtimes.archive(LINUX) }
        refute_match(/Upgrade|no longer/, error.message)
      ensure
        server.stop
      end
    end
    refute_match(/Upgrade|no longer/, unreachable_message(name))
  end

  def test_a_platform_the_release_has_no_runtime_for_fails_without_a_download
    server = LoopbackServer.new
    Dir.mktmpdir do |home|
      runtimes = Fledge::Runtimes.new(cache_home: File.join(home, ".cache"), releases: server.url("/r"),
        sums: write_sums(home, "other.tar.gz" => "other"))

      error = assert_raises(Fledge::Error) { runtimes.archive(LINUX) }
      assert_equal "The v#{Fledge::VERSION} release's SHA256SUMS lists no #{Fledge::Runtimes.file_name(LINUX)}, " \
        "so Fledge #{Fledge::VERSION} has no runtime for x86_64-linux to download.", error.message
      assert_empty server.requests
    end
  ensure
    server&.stop
  end

  # The release's SHA256SUMS is what sha256sum writes; anything else is
  # not one, and nothing is checked against it or kept.
  def test_a_release_sums_file_that_is_not_sha256sum_output_fails_and_is_not_kept
    server = LoopbackServer.new("#{RELEASE}/SHA256SUMS" => [200, {}, "<html>Not here</html>\n"])
    Dir.mktmpdir do |home|
      error = assert_raises(Fledge::Error) { Fledge::Runtimes.new(cache_home: File.join(home, ".cache"), releases: server.url("/r")).archive(LINUX) }
      assert_equal "#{server.url("#{RELEASE}/SHA256SUMS")} is not a SHA256SUMS file: its line 1 is not a SHA-256 " \
        "and a file name.", error.message
      refute_path_exists File.join(home, ".cache/fledge/runtimes/v#{Fledge::VERSION}/SHA256SUMS")
    end
  ensure
    server&.stop
  end

  private def unreachable_message(name)
    Dir.mktmpdir do |home|
      runtimes = Fledge::Runtimes.new(cache_home: File.join(home, ".cache"), releases: "http://127.0.0.1:1/r", sums: write_sums(home, name => "the runtime"), waits: [])
      assert_raises(Fledge::Error) { runtimes.archive(LINUX) }.message
    end
  end

  private def sums_text(bodies)
    bodies.map { |name, body| "#{Digest::SHA256.hexdigest(body)}  #{name}\n" }.join
  end

  private def write_sums(dir, bodies)
    path = File.join(dir, "SHA256SUMS")
    File.write(path, sums_text(bodies))
    path
  end

  private def write_cached_sums(home, bodies)
    path = File.join(home, ".cache/fledge/runtimes/v#{Fledge::VERSION}/SHA256SUMS")
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, sums_text(bodies))
  end
end
