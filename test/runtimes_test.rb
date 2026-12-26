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

  OUTFIT = FakeRuntime::OUTFIT
  OUTFIT_PATH = "/o/releases/download/v0.5.0/#{OUTFIT}".freeze
  KIT = Fledge::Runtimes.kit_name(LINUX)
  RUNTIME = Fledge::Runtimes.file_name(LINUX)

  def setup
    @dir = Dir.mktmpdir
    @home = File.join(@dir, "home")
    @cache = File.join(@home, "fledge", "runtimes")
    @folder = File.join(@dir, "folder")
    FileUtils.mkdir_p([@folder, @cache])
    @servers = []
  end

  def teardown
    @servers.each(&:stop)
    FileUtils.rm_rf(@dir)
  end

  def server(routes = {})
    LoopbackServer.new(routes).tap { |each| @servers << each }
  end

  # The bytes of a kit of +platform+'s runtime that says Outfit publishes
  # its archive at +url+, and of that archive, each as a release holds it.
  def parts(url = FakeRuntime::OUTFIT_URL, opt_in: false, extra: [])
    Dir.mktmpdir do |source|
      FakeRuntime.write(source, LINUX, opt_in:, extra:, outfit_url: url)
      [File.binread(File.join(source, Fledge::Runtimes.kit_name(LINUX, opt_in:))), File.binread(File.join(source, OUTFIT))]
    end
  end

  # A release of Outfit's, and one of Fledge's whose kit names it, on
  # loopback servers: the two servers, and the kit's bytes.
  def releases(kit_answer: nil, outfit_answer: nil)
    outfit = parts.last
    outfits = server(OUTFIT_PATH => outfit_answer || [200, {}, outfit])
    kit = parts(outfits.url(OUTFIT_PATH)).first
    ours = server("#{RELEASE}/SHA256SUMS" => [200, {}, sums_text("other.tar.gz" => "other", KIT => kit)],
      "#{RELEASE}/#{KIT}" => kit_answer || [200, {}, kit])
    [ours, outfits, kit, outfit]
  end

  def finder(**)
    Fledge::Runtimes.new(cache_home: @home, **)
  end

  def joined(kit, name = RUNTIME)
    File.join(@cache, Digest::SHA256.hexdigest(kit), name)
  end

  def launcher(runtime)
    Fledge::Archive.read(runtime, "#{File.basename(RUNTIME, Fledge::Runtimes::EXTENSION)}/launcher")
  end

  def folder_kit
    File.binread(File.join(@folder, KIT))
  end

  def folder_sums(kit = folder_kit)
    write_sums(@dir, KIT => kit)
  end

  # A finder asked for opt-in runtimes takes each platform's opt-in kit,
  # checked as any other, and never the default one beside it.
  def test_a_finder_for_opt_in_runtimes_takes_only_the_opt_in_kit
    FakeRuntime.write(@folder, LINUX)
    FakeRuntime.write(@folder, LINUX, opt_in: true, extra: [Fledge::Entry.file("copyleft", "")])
    name = Fledge::Runtimes.kit_name(LINUX, opt_in: true)
    sums = write_sums(@dir, KIT => folder_kit, name => File.binread(File.join(@folder, name)))
    runtime = joined(File.binread(File.join(@folder, name)), Fledge::Runtimes.file_name(LINUX, opt_in: true))

    assert_equal [runtime, runtime], [finder(folder: @folder, sums:, opt_in: true).archive(LINUX), finder(folder: @folder, sums:, opt_in: true).at_hand(LINUX)]
    File.delete(File.join(@folder, name))
    FileUtils.rm_f(File.join(@folder, Fledge::Runtimes.file_name(LINUX, opt_in: true)))
    error = assert_raises(Fledge::Error) { finder(folder: @folder, sums:, opt_in: true).archive(LINUX) }
    assert_equal "FLEDGE_RUNTIME_DIR is #{@folder}, which has no #{name}", error.message
    assert_nil finder(folder: @folder, sums:, opt_in: true).at_hand(LINUX)
  end

  # A finder made from another takes its settings, and the runtimes it
  # is told to take.
  def test_a_finder_made_from_another_takes_the_runtimes_it_is_told_to
    FakeRuntime.write(@folder, LINUX)
    FakeRuntime.write(@folder, LINUX, opt_in: true, extra: [Fledge::Entry.file("copyleft", "")])
    name = Fledge::Runtimes.kit_name(LINUX, opt_in: true)
    other = File.binread(File.join(@folder, name))
    sums = write_sums(@dir, KIT => folder_kit, name => other)
    runtimes = finder(folder: @folder, sums:)

    assert_equal [joined(other, Fledge::Runtimes.file_name(LINUX, opt_in: true)), joined(folder_kit)],
      [runtimes.with(opt_in: true).at_hand(LINUX), runtimes.with(opt_in: true).with(opt_in: false).at_hand(LINUX)]
  end

  # A release with no opt-in runtime for a platform builds nothing for
  # a project that asks for one: the default runtime differs from it.
  def test_a_platform_the_release_has_no_opt_in_runtime_for_fails_without_a_download
    release = server
    runtimes = finder(releases: release.url("/r"), opt_in: true, sums: write_sums(@dir, KIT => "the default kit"))

    error = assert_raises(Fledge::Error) { runtimes.archive(LINUX) }
    assert_equal "The v#{Fledge::VERSION} release's SHA256SUMS lists no #{Fledge::Runtimes.kit_name(LINUX, opt_in: true)}, " \
      "so Fledge #{Fledge::VERSION} has no opt-in runtime for x86_64-linux to download, and builds on no other " \
      "runtime in its place. To build on its default runtime, take accept-additional-license-obligations out of fledge.kdl.", error.message
    assert_empty release.requests
  end

  def test_the_runtime_directory_wins_and_is_the_only_place_looked
    FakeRuntime.write(@folder, LINUX)
    log = StringIO.new
    runtimes = finder(folder: @folder, releases: "http://127.0.0.1:1", log:, sums: folder_sums)

    runtime = runtimes.archive(LINUX)

    assert_equal [joined(folder_kit), FakeRuntime::LAUNCHER], [runtime, launcher(runtime)]
    assert_equal runtime, runtimes.at_hand(LINUX)
    assert_empty log.string, "parts that match are joined without a word"
    error = assert_raises(Fledge::Error) { runtimes.archive(Fledge::Platform.find("aarch64-linux")) }
    assert_equal "FLEDGE_RUNTIME_DIR is #{@folder}, which has no fledge-kit-#{Fledge::VERSION}-aarch64-linux.tar.gz", error.message
  end

  # A folder kept for an earlier Fledge holds a whole runtime, which this
  # one doesn't read, and the message says what to put in its place.
  def test_a_folder_that_holds_only_a_whole_runtime_says_what_it_takes
    File.write(File.join(@folder, RUNTIME), "a runtime as v0.32.0 published it")

    error = assert_raises(Fledge::Error) { finder(folder: @folder).archive(LINUX) }

    assert_equal "FLEDGE_RUNTIME_DIR is #{@folder}, which has no #{KIT}. It has #{RUNTIME}, which this Fledge doesn't read: it takes a " \
      "runtime in two files, #{KIT} from Fledge's release and the archive of Outfit's ruby that the kit names. Put both there.", error.message
    assert_nil finder(folder: @folder).at_hand(LINUX)
  end

  # A copy of a release in FLEDGE_RUNTIME_DIR, for a build with no
  # network, is checked as a download is: a damaged or substituted kit
  # stops the build, and the message says what to do.
  def test_a_kit_in_the_directory_that_does_not_match_the_release_fails_the_build
    FakeRuntime.write(@folder, LINUX)
    sums = write_sums(@dir, KIT => "the released kit")
    log = StringIO.new
    runtimes = finder(folder: @folder, log:, sums:)

    [-> { runtimes.archive(LINUX) }, -> { runtimes.at_hand(LINUX) }].each do |take|
      error = assert_raises(Fledge::Error, &take)
      assert_equal "FLEDGE_RUNTIME_DIR is #{@folder}, whose #{KIT} has SHA-256 #{Digest::SHA256.hexdigest(folder_kit)}, " \
        "but the v#{Fledge::VERSION} release's SHA256SUMS lists #{Digest::SHA256.hexdigest('the released kit')} for it. Copy it again " \
        "from the v#{Fledge::VERSION} release, or, if you built it yourself (rake runtime), set " \
        "FLEDGE_RUNTIME_DIR_UNCHECKED=1 to use it unchecked.", error.message
    end
    assert_empty log.string
  end

  # Fledge's own CI and its contributors build kits and then build apps
  # from them, at a version that may have no release yet. They say so,
  # nothing is asked of GitHub, and each build says that its kit is
  # unchecked.
  def test_a_kit_you_built_is_used_unchecked_when_you_say_so_and_the_build_says_so
    FakeRuntime.write(@folder, LINUX)
    notice = "#{KIT} in FLEDGE_RUNTIME_DIR (#{@folder}) is used unchecked, since FLEDGE_RUNTIME_DIR_UNCHECKED is set\n"
    release = server
    log = StringIO.new
    runtimes = finder(folder: @folder, unchecked: true, releases: release.url("/r"), log:)

    runtime = runtimes.archive(LINUX)
    assert_equal [runtime, runtime], [runtimes.archive(LINUX), runtimes.at_hand(LINUX)]
    assert_equal notice, log.string, "said once, however often the build takes the runtime"
    assert_empty release.requests
    sums = write_sums(@dir, KIT => "the released kit")
    assert_raises(Fledge::Error) { finder(folder: @folder, sums:).archive(LINUX) }
  end

  # FLEDGE_RUNTIME_DIR_UNCHECKED spares the kit, and never Outfit's
  # archive: the kit says which one it was tested with.
  def test_outfits_archive_is_checked_even_when_the_kit_is_not
    FakeRuntime.write(@folder, LINUX)
    File.write(File.join(@folder, OUTFIT), "another release's archive")

    error = assert_raises(Fledge::Error) { finder(folder: @folder, unchecked: true).archive(LINUX) }

    needed = "#{Digest::SHA256.hexdigest(parts.last)}. Copy the archive of Outfit's ruby that #{KIT} was tested with, in Outfit's release " \
      "v0.0.0 (#{FakeRuntime::OUTFIT_URL}). Two versions of Fledge can need different files of that name, so each needs a folder of its own."
    assert_equal "FLEDGE_RUNTIME_DIR is #{@folder}, whose #{OUTFIT} has SHA-256 " \
      "#{Digest::SHA256.hexdigest("another release's archive")}, not #{needed}", error.message
  end

  def test_a_folder_that_lacks_outfits_archive_says_which_release_it_needs
    FakeRuntime.write(@folder, LINUX)
    File.delete(File.join(@folder, OUTFIT))
    runtimes = finder(folder: @folder, unchecked: true)

    error = assert_raises(Fledge::Error) { runtimes.archive(LINUX) }

    assert_equal "FLEDGE_RUNTIME_DIR is #{@folder}, which has no #{OUTFIT}: copy the archive of Outfit's ruby that #{KIT} was tested " \
      "with, in Outfit's release v0.0.0 (#{FakeRuntime::OUTFIT_URL}). Two versions of Fledge can need different files of that name, " \
      "so each needs a folder of its own.", error.message
    assert_nil runtimes.at_hand(LINUX)
  end

  # fledge build --from downloads nothing, the release's SHA256SUMS
  # included: it takes a runtime only when this computer has both parts and
  # can check them, from FLEDGE_RUNTIME_DIR or the cache.
  def test_a_runtime_at_hand_is_one_this_computer_has_and_nothing_is_downloaded
    release, outfits, kit, outfit = releases
    assert_nil finder(releases: release.url("/r")).at_hand(LINUX), "nothing in the cache"
    File.binwrite(File.join(@cache, KIT), kit)
    assert_nil finder(releases: release.url("/r")).at_hand(LINUX), "no SHA256SUMS in the cache"
    write_cached_sums(KIT => kit)
    assert_nil finder(releases: release.url("/r")).at_hand(LINUX), "no archive of Outfit's in the cache"
    cached = File.join(@cache, "outfit", Digest::SHA256.hexdigest(outfit), OUTFIT)
    FileUtils.mkdir_p(File.dirname(cached))
    File.binwrite(cached, outfit)

    assert_equal joined(kit), finder(releases: release.url("/r")).at_hand(LINUX)
    assert_nil finder(releases: release.url("/r")).at_hand(Fledge::Platform.find("aarch64-linux"))
    File.write(cached, "swapped in the cache")
    assert_nil finder(releases: release.url("/r")).at_hand(LINUX)
    File.binwrite(cached, outfit)
    File.write(File.join(@cache, KIT), "swapped in the cache")
    assert_nil finder(releases: release.url("/r")).at_hand(LINUX)
    assert_empty release.requests + outfits.requests
  end

  def test_a_kit_in_the_directory_is_not_at_hand_unchecked_when_the_release_was_never_read
    release = server
    FakeRuntime.write(@folder, LINUX)

    error = assert_raises(Fledge::Error) { finder(folder: @folder, releases: release.url("/r")).at_hand(LINUX) }

    assert_equal "FLEDGE_RUNTIME_DIR is #{@folder}, and #{KIT} can't be checked without the v#{Fledge::VERSION} release's SHA256SUMS, " \
      "which fledge build --from doesn't download. Build once without --from, or set FLEDGE_RUNTIME_DIR_UNCHECKED=1 to use it " \
      "unchecked.", error.message
    assert_empty release.requests
  end

  def test_the_cache_is_in_the_cache_home_or_dot_cache_at_home
    assert_equal File.expand_path("/x/fledge/runtimes"), Fledge::Runtimes.new(cache_home: "/x").cache
    home = File.expand_path(File.join(Dir.home, ".cache/fledge/runtimes"))
    assert_equal [home, home], [Fledge::Runtimes.new.cache, Fledge::Runtimes.new(cache_home: "").cache]
  end

  # The release names the kit this Fledge takes and vouches for its
  # bytes, and the kit does so for Outfit's archive: each is read once and
  # kept in the cache, so that later builds need no network.
  def test_missing_parts_download_into_the_cache_and_the_next_build_reads_them_there
    release, outfits, kit, outfit = releases
    log = StringIO.new

    runtime = finder(releases: release.url("/r"), log:).archive(LINUX)

    assert_equal [joined(kit), FakeRuntime::LAUNCHER], [runtime, launcher(runtime)]
    assert_equal "Downloading SHA256SUMS from #{release.url(RELEASE)}\nDownloading #{KIT} from #{release.url(RELEASE)}\n" \
      "Downloading #{OUTFIT} from #{outfits.url(File.dirname(OUTFIT_PATH))}\n", log.string
    assert_equal kit, File.binread(File.join(@cache, KIT))
    assert_equal outfit, File.binread(File.join(@cache, "outfit", Digest::SHA256.hexdigest(outfit), OUTFIT))
    log = StringIO.new
    assert_equal runtime, finder(releases: release.url("/r"), log:).archive(LINUX)
    assert_equal [2, 1, ""], [release.requests.size, outfits.requests.size, log.string]
  end

  TOOL = "the program's bytes"
  TOOL_SHA256 = Digest::SHA256.hexdigest(TOOL)

  # A program a build needs beyond its runtime comes as the runtime does:
  # downloaded once, having said what, from where, and how large, and
  # checked by the SHA-256 it is pinned to.
  def test_a_program_is_downloaded_once_and_read_from_the_cache_after
    host = server("/releases/tool.tar.gz" => [200, {}, TOOL])
    url = host.url("/releases/tool.tar.gz")
    log = StringIO.new

    path = finder(log:).tool(url, sha256: TOOL_SHA256, note: "tool 1.0 (2.0 MB)")

    assert_equal [File.join(@cache, "tools", TOOL_SHA256, "tool.tar.gz"), TOOL], [path, File.binread(path)]
    assert_equal "Downloading tool.tar.gz, tool 1.0 (2.0 MB), from #{host.url('/releases')}\n", log.string
    assert_equal path, finder(log:).tool(url, sha256: TOOL_SHA256, note: "tool 1.0 (2.0 MB)")
    assert_equal 1, host.requests.size
  end

  def test_a_program_comes_from_the_mirror_when_one_is_set
    mirror = server("/fledge/v#{Fledge::VERSION}/tool.tar.gz" => [200, {}, TOOL])

    path = finder(mirror: mirror.url("/fledge")).tool("http://127.0.0.1:1/tool.tar.gz", sha256: TOOL_SHA256, note: "tool")

    assert_equal TOOL, File.binread(path)
  end

  def test_a_program_of_other_bytes_on_the_mirror_is_refused
    mirror = server("/v#{Fledge::VERSION}/tool.tar.gz" => [200, {}, "tampered"])

    error = assert_raises(Fledge::Error) { finder(mirror: mirror.url("")).tool("http://127.0.0.1:1/tool.tar.gz", sha256: TOOL_SHA256, note: "tool") }

    assert_equal "FLEDGE_RUNTIME_MIRROR is #{mirror.url('')}, whose tool.tar.gz has SHA-256 #{Digest::SHA256.hexdigest('tampered')}, " \
      "but Fledge #{Fledge::VERSION} pins #{TOOL_SHA256}. The mirror does not hold the file that was released; nothing was saved.", error.message
  end

  def test_a_program_its_release_no_longer_has_says_what_to_do
    host = server({})
    url = host.url("/tool.tar.gz")

    error = assert_raises(Fledge::Error) { finder.tool(url, sha256: TOOL_SHA256, note: "tool 1.0") }

    assert_equal "could not download #{url}: 404 X. It is tool 1.0, which Fledge #{Fledge::VERSION} downloads from there. " \
      "Upgrade Fledge: its releases are listed at #{Fledge::Runtimes::RELEASES_PAGE}.", error.message
  end

  # A tool in several files is downloaded a file at a time.
  def test_the_files_of_a_tool_are_each_downloaded_and_checked
    host = server("/one.deb" => [200, {}, TOOL], "/two.deb" => [200, {}, "other"])
    files = { "one.deb" => TOOL_SHA256, "two.deb" => Digest::SHA256.hexdigest("other") }
      .map { |name, sha256| { url: host.url("/#{name}"), sha256:, note: "a part" } }

    assert_equal(files.map { |file| File.join(@cache, "tools", file[:sha256], File.basename(file[:url])) }, finder.tools(files))
  end

  COMPANION = "fledge-tool-#{Fledge::VERSION}-arm64-darwin.tar.gz".freeze

  # Another file of Fledge's release is taken and checked as a kit is.
  def test_a_file_of_the_release_is_downloaded_once_and_checked_by_its_sums
    release = server("#{RELEASE}/#{COMPANION}" => [200, {}, TOOL], "#{RELEASE}/SHA256SUMS" => [200, {}, "#{TOOL_SHA256}  #{COMPANION}\n"])
    log = StringIO.new

    path = finder(releases: release.url("/r"), log:).companion(COMPANION, note: "a tool (2.0 MB)")

    assert_equal [File.join(@cache, COMPANION), TOOL], [path, File.binread(path)]
    assert_includes log.string, "Downloading #{COMPANION}, a tool (2.0 MB), from #{release.url(RELEASE)}\n"
    assert_equal path, finder(releases: release.url("/r"), log:).companion(COMPANION, note: "a tool (2.0 MB)")
    assert_equal 2, release.requests.size
  end

  def test_a_file_of_other_bytes_than_the_release_lists_is_refused
    release = server("#{RELEASE}/#{COMPANION}" => [200, {}, "tampered"], "#{RELEASE}/SHA256SUMS" => [200, {}, "#{TOOL_SHA256}  #{COMPANION}\n"])

    assert_raises(Fledge::Download::Mismatch) { finder(releases: release.url("/r")).companion(COMPANION, note: "a tool") }
    refute_path_exists File.join(@cache, COMPANION)
  end

  def test_a_file_the_release_does_not_list_is_refused
    release = server("#{RELEASE}/SHA256SUMS" => [200, {}, "#{TOOL_SHA256}  #{KIT}\n"])

    error = assert_raises(Fledge::Error) { finder(releases: release.url("/r")).companion(COMPANION, note: "a tool") }

    assert_equal "The v#{Fledge::VERSION} release's SHA256SUMS lists no #{COMPANION}, which is a tool.", error.message
  end

  def test_a_file_of_the_release_comes_from_the_directory_alone_when_one_is_set
    error = assert_raises(Fledge::Error) { finder(folder: @folder).companion(COMPANION, note: "a tool") }
    assert_equal "FLEDGE_RUNTIME_DIR is #{@folder}, which has no #{COMPANION}: copy it there from Fledge's v#{Fledge::VERSION} release " \
      "(#{Fledge::Runtimes::RELEASES_PAGE}/tag/v#{Fledge::VERSION}). It is a tool.", error.message

    File.binwrite(File.join(@folder, COMPANION), TOOL)
    sums = File.join(@dir, "SHA256SUMS")
    File.write(sums, "#{TOOL_SHA256}  #{COMPANION}\n")
    assert_equal File.join(@folder, COMPANION), finder(folder: @folder, sums:).companion(COMPANION, note: "a tool")

    File.write(sums, "#{'0' * 64}  #{COMPANION}\n")
    error = assert_raises(Fledge::Error) { finder(folder: @folder, sums:).companion(COMPANION, note: "a tool") }
    assert_includes error.message, "whose #{COMPANION} has SHA-256 #{TOOL_SHA256}"
  end

  def test_makensis_is_named_for_the_computers_it_runs_on
    names = %w[arm64-darwin x86_64-linux x86_64-linux-musl aarch64-linux].map { |name| Fledge::Runtimes.makensis_name(Fledge::Platform.find(name), version: "1.2.3") }

    assert_equal %w[arm64-darwin x86_64-linux-musl x86_64-linux-musl aarch64-linux-musl].map { |build| "fledge-makensis-1.2.3-#{build}.tar.gz" }, names
  end

  # FLEDGE_RUNTIME_DIR is the only place looked, and what it holds must
  # match the pin.
  def test_a_program_in_the_directory_must_be_the_pinned_one
    File.binwrite(File.join(@folder, "tool.tar.gz"), TOOL)
    url = "https://example.com/tool.tar.gz"
    assert_equal File.join(@folder, "tool.tar.gz"), finder(folder: @folder).tool(url, sha256: TOOL_SHA256, note: "tool")

    error = assert_raises(Fledge::Error) { finder(folder: @folder).tool(url, sha256: "0" * 64, note: "tool") }

    assert_equal "FLEDGE_RUNTIME_DIR is #{@folder}, whose tool.tar.gz has SHA-256 #{TOOL_SHA256}, not #{'0' * 64}. " \
      "Copy it again from #{url}.", error.message
  end

  # A kit of another Fledge on the same ruby, here the opt-in one, finds
  # Outfit's archive in the cache.
  def test_an_archive_of_outfits_in_the_cache_is_not_downloaded_again
    release, outfits, _kit, outfit = releases
    finder(releases: release.url("/r")).archive(LINUX)
    name = Fledge::Runtimes.kit_name(LINUX, opt_in: true)
    other = parts(outfits.url(OUTFIT_PATH), opt_in: true).first
    File.binwrite(File.join(@cache, name), other)
    write_cached_sums(name => other)

    finder(opt_in: true).archive(LINUX)

    assert_equal 1, outfits.requests.size
    assert_equal outfit, parts.last
  end

  # A cache is a folder anyone with the account can write to; what it
  # holds is trusted only as far as the release's SHA256SUMS and the kit
  # vouch.
  def test_damaged_parts_in_the_cache_are_downloaded_again
    release, outfits, kit, outfit = releases
    finder(releases: release.url("/r")).archive(LINUX)
    cached = File.join(@cache, "outfit", Digest::SHA256.hexdigest(outfit), OUTFIT)
    File.write(File.join(@cache, KIT), "swapped in the cache")
    File.write(cached, "half")
    log = StringIO.new

    finder(releases: release.url("/r"), log:).archive(LINUX)

    assert_equal [kit, outfit], [File.binread(File.join(@cache, KIT)), File.binread(cached)]
    assert_equal "#{File.join(@cache, KIT)} does not match the v#{Fledge::VERSION} release's SHA256SUMS; downloading it again\n" \
      "Downloading #{KIT} from #{release.url(RELEASE)}\n#{cached} does not match the kit; downloading it again\n" \
      "Downloading #{OUTFIT} from #{outfits.url(File.dirname(OUTFIT_PATH))}\n", log.string
  end

  def test_a_damaged_kit_in_the_cache_is_downloaded_again_with_no_log_to_say_so
    release, _outfits, kit, = releases
    finder(releases: release.url("/r")).archive(LINUX)
    File.write(File.join(@cache, KIT), "swapped in the cache")

    finder(releases: release.url("/r")).archive(LINUX)

    assert_equal kit, File.binread(File.join(@cache, KIT))
  end

  def test_a_damaged_or_half_written_runtime_in_the_cache_is_joined_again
    FakeRuntime.write(@folder, LINUX)
    log = StringIO.new
    runtime = finder(folder: @folder, unchecked: true).archive(LINUX)
    File.write(runtime, "half")

    assert_equal runtime, finder(folder: @folder, unchecked: true, log:).archive(LINUX)
    assert_equal FakeRuntime::LAUNCHER, launcher(runtime)
    assert_includes log.string, "#{runtime} is damaged; joining it again\n"
    File.delete("#{runtime}.sha256")
    File.write(runtime, "stopped before its record was written")
    assert_equal FakeRuntime::LAUNCHER, launcher(finder(folder: @folder, unchecked: true).archive(LINUX))
  end

  # A runtime that is whole is taken as it is, and a damaged one is joined
  # again whether or not there is a log to say so.
  def test_a_whole_runtime_is_not_joined_again
    FakeRuntime.write(@folder, LINUX)
    runtime = finder(folder: @folder, unchecked: true).archive(LINUX)
    File.utime(Time.at(0), Time.at(0), runtime)

    assert_equal runtime, finder(folder: @folder, unchecked: true).archive(LINUX)
    assert_equal Time.at(0), File.mtime(runtime)
    File.write(runtime, "half")
    assert_equal FakeRuntime::LAUNCHER, launcher(finder(folder: @folder, unchecked: true).archive(LINUX))
  end

  # Builds with different kits of one version, as a contributor's rebuilds
  # are, each keep their runtime.
  def test_two_kits_of_one_version_never_replace_each_others_runtime
    FakeRuntime.write(@folder, LINUX)
    first = finder(folder: @folder, unchecked: true).archive(LINUX)
    FakeRuntime.write(@folder, LINUX, launcher: "rebuilt\n")

    second = finder(folder: @folder, unchecked: true).archive(LINUX)

    refute_equal first, second
    assert_equal [FakeRuntime::LAUNCHER, "rebuilt\n"], [launcher(first), launcher(second)]
  end

  # Processes that want one runtime at once take turns.
  def test_a_build_waits_for_another_that_is_joining_the_runtime
    FakeRuntime.write(@folder, LINUX)
    runtime = joined(folder_kit)
    FileUtils.mkdir_p(File.dirname(runtime))
    log = StringIO.new
    thread = nil
    Fledge::FileLock.hold(runtime, waiting: "unused") do
      thread = Thread.new { finder(folder: @folder, unchecked: true, log:).archive(LINUX) }
      sleep 0.01 until log.string.include?("waiting") || !thread.alive?
      refute_path_exists runtime
    end

    assert_equal runtime, thread.value
    assert_includes log.string, "waiting for another build to join #{RUNTIME}\n"
  end

  # FLEDGE_RUNTIME_MIRROR replaces where the bytes of both parts come from,
  # as UV_PYTHON_INSTALL_MIRROR replaces python-build-standalone's: the same
  # tag folder and file names. What they must be still comes from the
  # release on GitHub.
  def test_a_mirror_serves_both_parts_and_the_release_on_github_vouches_for_the_kit
    kit, outfit = parts
    tag = "/fledge/v#{Fledge::VERSION}"
    mirror = server("#{tag}/#{KIT}" => [200, {}, kit], "#{tag}/#{OUTFIT}" => [200, {}, outfit])
    release = server("#{RELEASE}/SHA256SUMS" => [200, {}, sums_text(KIT => kit)])
    log = StringIO.new
    runtimes = finder(mirror: "#{mirror.url('/fledge')}//", releases: release.url("/r"), log:)

    runtime = runtimes.archive(LINUX)

    assert_equal [joined(kit), runtime], [runtime, runtimes.archive(LINUX)]
    assert_equal "Downloading SHA256SUMS from #{release.url(RELEASE)}\n" \
      "Downloading #{KIT} from #{mirror.url('/fledge')}/v#{Fledge::VERSION}\n" \
      "Downloading #{OUTFIT} from #{mirror.url('/fledge')}/v#{Fledge::VERSION}\n", log.string
    assert_equal ["#{tag}/#{KIT}", "#{tag}/#{OUTFIT}"], mirror.requests
    assert_equal ["#{RELEASE}/SHA256SUMS"], release.requests
  end

  # What pins each part makes any host safe to download from; it also makes
  # a host that serves other bytes plain to see.
  def test_a_mirror_that_serves_other_bytes_is_refused_naming_it_and_both_sha256s
    kit, outfit = parts
    tag = "/v#{Fledge::VERSION}"
    tampered = "tampered"
    mirror = server("#{tag}/#{KIT}" => [200, {}, tampered])
    sums = write_sums(@dir, KIT => kit)

    error = assert_raises(Fledge::Error) { finder(mirror: mirror.url(""), releases: "http://127.0.0.1:1", sums:).archive(LINUX) }

    assert_equal "FLEDGE_RUNTIME_MIRROR is #{mirror.url('')}, whose #{KIT} has SHA-256 #{Digest::SHA256.hexdigest(tampered)}, " \
      "but the v#{Fledge::VERSION} release's SHA256SUMS lists #{Digest::SHA256.hexdigest(kit)}. " \
      "The mirror does not hold the file that was released; nothing was saved.", error.message
    refute_path_exists File.join(@cache, KIT)

    mirror = server("#{tag}/#{KIT}" => [200, {}, kit], "#{tag}/#{OUTFIT}" => [200, {}, tampered])
    error = assert_raises(Fledge::Error) { finder(mirror: mirror.url(""), releases: "http://127.0.0.1:1", sums:).archive(LINUX) }
    assert_equal "FLEDGE_RUNTIME_MIRROR is #{mirror.url('')}, whose #{OUTFIT} has SHA-256 #{Digest::SHA256.hexdigest(tampered)}, " \
      "but #{File.join(@cache, KIT)} was tested with one whose SHA-256 is #{Digest::SHA256.hexdigest(outfit)}. " \
      "The mirror does not hold the file that was released; nothing was saved.", error.message
  end

  # A mirror is chosen on purpose, often because the release's host is
  # slow or far; a file it lacks fails rather than quietly coming from
  # elsewhere, as uv and rustup do with theirs.
  def test_a_mirror_without_a_file_fails_and_does_not_fall_back
    release, outfits, kit, = releases
    mirror = server
    sums = write_sums(@dir, KIT => kit)

    error = assert_raises(Fledge::Error) { finder(mirror: mirror.url("/m"), releases: release.url("/r"), sums:).archive(LINUX) }
    assert_equal "FLEDGE_RUNTIME_MIRROR is #{mirror.url('/m')}: could not download #{mirror.url("/m/v#{Fledge::VERSION}/#{KIT}")}: 404 X", error.message

    mirror = server("/v#{Fledge::VERSION}/#{KIT}" => [200, {}, kit])
    error = assert_raises(Fledge::Error) { finder(mirror: mirror.url(""), releases: release.url("/r"), sums:).archive(LINUX) }
    assert_equal "FLEDGE_RUNTIME_MIRROR is #{mirror.url('')}: could not download #{mirror.url("/v#{Fledge::VERSION}/#{OUTFIT}")}: 404 X", error.message
    assert_empty release.requests + outfits.requests
  end

  # GitHub's release downloads answer 5xx now and then and pass a moment
  # later.
  def test_a_release_that_fails_for_a_moment_is_asked_again_and_the_log_says_so
    kit, outfit = parts
    bad = [502, {}, "Bad Gateway"]
    outfit_answers = [bad, [200, {}, outfit]]
    outfits = server(OUTFIT_PATH => -> { outfit_answers.shift })
    kit = parts(outfits.url(OUTFIT_PATH)).first
    sums = [bad, [200, {}, sums_text(KIT => kit)]]
    kits = [bad, [200, {}, kit]]
    release = server("#{RELEASE}/SHA256SUMS" => -> { sums.shift }, "#{RELEASE}/#{KIT}" => -> { kits.shift })
    log = StringIO.new

    runtime = finder(releases: release.url("/r"), log:, waits: [0, 0]).archive(LINUX)

    assert_equal FakeRuntime::LAUNCHER, launcher(runtime)
    again = ": 502 X; trying again in 0 seconds (2 of 3)\n"
    assert_equal "Downloading SHA256SUMS from #{release.url(RELEASE)}\n" \
      "could not download #{release.url("#{RELEASE}/SHA256SUMS")}#{again}" \
      "Downloading #{KIT} from #{release.url(RELEASE)}\n" \
      "could not download #{release.url("#{RELEASE}/#{KIT}")}#{again}" \
      "Downloading #{OUTFIT} from #{outfits.url(File.dirname(OUTFIT_PATH))}\n" \
      "could not download #{outfits.url(OUTFIT_PATH)}#{again}", log.string
  end

  # A mirror is asked again as the release is, and still not passed over
  # when it keeps failing.
  def test_a_mirror_that_keeps_failing_is_asked_again_and_then_fails_without_the_release
    release = server
    mirror = server("/v#{Fledge::VERSION}/#{KIT}" => [503, {}, "down"])
    runtimes = finder(mirror: mirror.url(""), releases: release.url("/r"), sums: write_sums(@dir, KIT => "the kit"), waits: [0, 0])

    error = assert_raises(Fledge::Error) { runtimes.archive(LINUX) }

    assert_equal "FLEDGE_RUNTIME_MIRROR is #{mirror.url('')}: could not download #{mirror.url("/v#{Fledge::VERSION}/#{KIT}")}: 503 X", error.message
    assert_equal 3, mirror.requests.size
    assert_empty release.requests
  end

  def test_the_runtime_directory_wins_over_a_mirror
    FakeRuntime.write(@folder, LINUX)

    assert_equal joined(folder_kit), finder(folder: @folder, mirror: "http://127.0.0.1:1", sums: folder_sums).archive(LINUX)
  end

  # A Fledge whose version has no release, as one installed from a commit
  # between releases, has nothing to download and nothing to check a kit
  # against.
  def test_a_fledge_with_no_release_fails_without_downloading_a_runtime
    release = server
    FakeRuntime.write(@folder, LINUX)
    [nil, @folder].each do |folder|
      error = assert_raises(Fledge::Error) { finder(folder:, releases: release.url("/r")).archive(LINUX) }
      assert_equal "could not download #{release.url("#{RELEASE}/SHA256SUMS")}: 404 X. Fledge #{Fledge::VERSION}'s SHA256SUMS " \
        "is no longer available there. #{UPGRADE}", error.message
    end
    assert_equal ["#{RELEASE}/SHA256SUMS"] * 2, release.requests
    refute_path_exists File.join(@cache, "v#{Fledge::VERSION}/SHA256SUMS")
  end

  # A release, or a kit in it, may be withdrawn, for a license among other
  # reasons: each answer that says the file is gone recommends an upgrade,
  # for a default runtime and an opt-in one.
  def test_a_kit_the_release_no_longer_has_recommends_an_upgrade
    [404, 410, 451].product([false, true]).each do |status, opt_in|
      name = Fledge::Runtimes.kit_name(LINUX, opt_in:)
      release = server("#{RELEASE}/#{name}" => [status, {}, "gone"])
      runtimes = finder(releases: release.url("/r"), sums: write_sums(@dir, name => "the kit"), opt_in:)

      error = assert_raises(Fledge::Error) { runtimes.archive(LINUX) }
      assert_equal "could not download #{release.url("#{RELEASE}/#{name}")}: #{status} X. Fledge #{Fledge::VERSION}'s #{name} " \
        "is no longer available there. #{UPGRADE}", error.message
    end
  end

  def test_an_archive_outfits_release_no_longer_has_recommends_an_upgrade
    release, outfits, = releases(outfit_answer: [404, {}, "gone"])

    error = assert_raises(Fledge::Error) { finder(releases: release.url("/r")).archive(LINUX) }

    assert_equal "could not download #{outfits.url(OUTFIT_PATH)}: 404 X. Outfit's release v0.5.0 no longer has #{OUTFIT}, which Fledge " \
      "#{Fledge::VERSION} builds on. Upgrade Fledge: its releases are listed at https://github.com/setdef/Fledge/releases.", error.message
  end

  # An answer that says nothing about the version is no reason to upgrade.
  def test_a_failure_that_says_nothing_about_the_version_recommends_no_upgrade
    [403, 500].each do |status|
      release = server("#{RELEASE}/#{KIT}" => [status, {}, "no"])
      runtimes = finder(releases: release.url("/r"), sums: write_sums(@dir, KIT => "the kit"), waits: [])

      error = assert_raises(Fledge::Error) { runtimes.archive(LINUX) }
      refute_match(/Upgrade|no longer/, error.message)
    end
    runtimes = finder(releases: "http://127.0.0.1:1/r", sums: write_sums(@dir, KIT => "the kit"), waits: [])
    refute_match(/Upgrade|no longer/, assert_raises(Fledge::Error) { runtimes.archive(LINUX) }.message)
    release, = releases(outfit_answer: [500, {}, "no"])
    refute_match(/Upgrade|no longer/, assert_raises(Fledge::Error) { finder(releases: release.url("/r"), waits: []).archive(LINUX) }.message)
  end

  def test_a_platform_the_release_has_no_runtime_for_fails_without_a_download
    release = server
    runtimes = finder(releases: release.url("/r"), sums: write_sums(@dir, "other.tar.gz" => "other"))

    error = assert_raises(Fledge::Error) { runtimes.archive(LINUX) }

    assert_equal "The v#{Fledge::VERSION} release's SHA256SUMS lists no #{KIT}, so Fledge #{Fledge::VERSION} has no runtime " \
      "for x86_64-linux to download.", error.message
    assert_empty release.requests
  end

  # With no mirror, what went wrong is said as the download says it.
  def test_a_download_that_the_release_refuses_or_damages_says_no_more_than_that
    sums = write_sums(@dir, KIT => "the kit")
    release = server("#{RELEASE}/#{KIT}" => [200, {}, "another"])
    error = assert_raises(Fledge::Download::Mismatch) { finder(releases: release.url("/r"), sums:).archive(LINUX) }
    assert_equal "#{release.url("#{RELEASE}/#{KIT}")} has SHA-256 #{Digest::SHA256.hexdigest('another')}, but " \
      "#{Digest::SHA256.hexdigest('the kit')} was expected. The file changed since it was pinned, or the download was damaged; " \
      "nothing was saved.", error.message

    release = server("#{RELEASE}/#{KIT}" => [403, {}, "no"])
    error = assert_raises(Fledge::Download::Refused) { finder(releases: release.url("/r"), sums:).archive(LINUX) }
    assert_equal "could not download #{release.url("#{RELEASE}/#{KIT}")}: 403 X", error.message
  end

  # A SHA256SUMS may end in a blank line, or hold one.
  def test_blank_lines_in_the_release_sums_are_passed_over
    FakeRuntime.write(@folder, LINUX)
    sums = folder_sums
    File.write(sums, "\n   \n#{File.read(sums)}\n")

    assert_equal joined(folder_kit), finder(folder: @folder, sums:).archive(LINUX)
  end

  # The release's SHA256SUMS is what sha256sum writes; anything else is
  # not one, and nothing is checked against it or kept.
  def test_a_release_sums_file_that_is_not_sha256sum_output_fails_and_is_not_kept
    release = server("#{RELEASE}/SHA256SUMS" => [200, {}, "<html>Not here</html>\n"])

    error = assert_raises(Fledge::Error) { finder(releases: release.url("/r")).archive(LINUX) }

    assert_equal "#{release.url("#{RELEASE}/SHA256SUMS")} is not a SHA256SUMS file: its line 1 is not a SHA-256 " \
      "and a file name.", error.message
    refute_path_exists File.join(@cache, "v#{Fledge::VERSION}/SHA256SUMS")
  end

  private def sums_text(bodies)
    bodies.map { |name, body| "#{Digest::SHA256.hexdigest(body)}  #{name}\n" }.join
  end

  private def write_sums(dir, bodies)
    path = File.join(dir, "SHA256SUMS")
    File.write(path, sums_text(bodies))
    path
  end

  private def write_cached_sums(bodies)
    path = File.join(@cache, "v#{Fledge::VERSION}/SHA256SUMS")
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, sums_text(bodies))
  end
end
