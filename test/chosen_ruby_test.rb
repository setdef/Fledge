# frozen_string_literal: true

require "digest"
require "json"
require "stringio"
require_relative "test_helper"
require_relative "support/binaries"
require_relative "support/loopback_server"
require_relative "support/outfit_pair"
require "fledge/chosen_ruby"

# Fledge::Runtimes joining this version's kit with the ruby of a release of
# Outfit's that a project chose, from local servers that stand for GitHub
# and for a mirror, or from a folder.
class ChosenRubyTest < Minitest::Test
  LINUX = Fledge::Platform.find("x86_64-linux")
  KIT = Fledge::Runtimes.kit_name(LINUX)
  TESTED = "ruby-4.1.0.x86_64_linux.tar.gz"
  PREVIEW = "ruby-4.1.0-preview7.x86_64_linux.tar.gz"
  FOLDER = "/outfit-rb/builds/releases/download/v0.5.3"

  # What each message that refuses a choice ends with.
  ADVICE = "Choose another release in fledge.kdl, from https://github.com/outfit-rb/builds/releases, or take the ruby node out to build on the " \
    "ruby that Fledge #{Fledge::VERSION} was tested with.".freeze

  def setup
    @dir = Dir.mktmpdir
    @home = File.join(@dir, "home")
    @cache = File.join(@home, "fledge", "runtimes")
    @folder = File.join(@dir, "folder")
    FileUtils.mkdir_p([@folder, @cache])
    @pair = OutfitPair.new(@dir)
    @tested = @pair.outfit(OutfitPair.url("1.0.0"))
    @servers = []
    @log = StringIO.new
  end

  def teardown
    @servers.each(&:stop)
    FileUtils.rm_rf(@dir)
  end

  def server(routes = {})
    LoopbackServer.new(routes).tap { |each| @servers << each }
  end

  # The archive of a chosen ruby that runs on the oldest system Fledge's
  # apps do.
  def preview(name = PREVIEW, bytes: Binaries.elf(needed: %w[libstdc++.so.6 libc.so.6], versions: %w[GLIBCXX_3.4.24 CXXABI_1.3.11 GLIBC_2.2.5]), more: {})
    libruby = { bytes:, mode: 0o755 }
    @pair.outfit(OutfitPair.url("0.5.3", name), library: "4.1.0+8", more: { "lib/libruby.so.4.1.0" => libruby }.merge(more))
  end

  # A server that has the release 0.5.3 of outfit-rb/builds, with +archives+
  # by their names. +sums+ is what its SHA256SUMS lists besides.
  def outfits(archives = { PREVIEW => preview }, sums: {})
    listed = archives.transform_values { |path| Digest::SHA256.file(path).hexdigest }.merge(sums)
    text = listed.map { |name, sha256| "#{sha256}  #{name}\n" }.join
    server(archives.to_h { |name, path| ["#{FOLDER}/#{name}", [200, {}, File.binread(path)]] }.merge("#{FOLDER}/SHA256SUMS" => [200, {}, text]))
  end

  def choice(release = "0.5.3")
    Fledge::RubyChoice.new(repository: "outfit-rb/builds", release:)
  end

  # Runtimes in a folder that has the kit, on the release 0.5.3 of +host+.
  def runtimes(host, choice: self.choice, opt_in: false, **)
    path = File.join(@folder, Fledge::Runtimes.kit_name(LINUX, opt_in:))
    FileUtils.cp(@pair.kit(@tested), path) unless File.file?(path)
    Fledge::Runtimes.new(cache_home: @home, log: @log, opt_in:, waits: [], chosen: Fledge::ChosenRuby.new(choice, host: host.url("")), folder: @folder, unchecked: true, **)
  end

  # Runtimes from +host+'s and Fledge's releases, or from a mirror.
  def released(host, **)
    kit = File.binread(@pair.kit(@tested))
    sums = File.join(@dir, "SHA256SUMS")
    File.write(sums, "#{Digest::SHA256.hexdigest(kit)}  #{KIT}\n")
    @ours = server("/r/v#{Fledge::VERSION}/#{KIT}" => [200, {}, kit])
    Fledge::Runtimes.new(cache_home: @home, log: @log, waits: [], sums:, releases: @ours.url("/r"), chosen: Fledge::ChosenRuby.new(choice, host: host.url("")), **)
  end

  def refused(runtimes)
    assert_raises(Fledge::Error) { runtimes.archive(LINUX) }.message
  end

  def text(runtime, path)
    Fledge::Archive.read(runtime, "#{OutfitPair::TOP}/#{path}")
  end

  def test_a_runtime_is_made_of_this_versions_kit_and_the_chosen_releases_ruby
    host = outfits
    runtime = released(host).archive(LINUX)

    assert_equal ["Fledge's ruby\n", "# Fledge's RubyGems defaults\n"], [text(runtime, "bin/ruby"), text(runtime, "lib/ruby/4.1.0+8/rubygems/defaults/operating_system.rb")]
    assert_includes text(runtime, "notices/NOTICES.txt"), "#{host.url(FOLDER)}/ruby-4.1.0-preview7.x86_64_linux.notices.txt"
    assert_equal ["#{FOLDER}/SHA256SUMS", "#{FOLDER}/#{PREVIEW}"], host.requests
    assert_equal "Downloading #{KIT} from #{@ours.url("/r/v#{Fledge::VERSION}")}\nDownloading SHA256SUMS from #{host.url(FOLDER)}\n" \
      "Downloading #{PREVIEW} from #{host.url(FOLDER)}\n", @log.string
  end

  # The archive is kept by its SHA-256, as a tested one is, and the
  # release's SHA256SUMS beside it, so a later build, of any project or
  # version of Fledge, reads neither again.
  def test_a_computer_that_has_the_archive_builds_without_the_network
    host = outfits
    first = released(host).archive(LINUX)
    asked = host.requests.size

    assert_equal [first, first], [released(host).archive(LINUX), released(host).at_hand(LINUX)]
    assert_equal asked, host.requests.size
    assert_path_exists File.join(@cache, "outfit-rb/builds/v0.5.3/SHA256SUMS")
    assert_path_exists File.join(@cache, "outfit", Digest::SHA256.file(preview).hexdigest, PREVIEW)
  end

  def test_a_chosen_and_a_tested_runtime_never_take_each_others_place
    chosen = released(outfits).archive(LINUX)
    cached = File.join(@cache, "outfit", Digest::SHA256.file(@tested).hexdigest, TESTED)
    FileUtils.mkdir_p(File.dirname(cached))
    FileUtils.cp(@tested, cached)
    tested = Fledge::Runtimes.new(cache_home: @home, sums: File.join(@dir, "SHA256SUMS")).archive(LINUX)

    refute_equal chosen, tested
    assert_equal TESTED, Fledge::Runtimes.new(cache_home: @home, sums: File.join(@dir, "SHA256SUMS")).ruby(LINUX).name
    assert_equal "# Fledge's RubyGems defaults\n", text(tested, "lib/ruby/4.1.0/rubygems/defaults/operating_system.rb")
  end

  def test_nothing_is_at_hand_of_a_release_that_was_never_read_or_an_archive_that_is_not_there
    host = outfits

    assert_nil runtimes(host).at_hand(LINUX), "no SHA256SUMS in the cache"
    refused(runtimes(host))

    assert_nil runtimes(host).at_hand(LINUX), "no archive in the folder"
    assert_equal ["#{FOLDER}/SHA256SUMS"], host.requests
  end

  # Releases give their archives the same names, so a mirror and a folder
  # have each in a folder of the release's name.
  def test_a_mirror_has_the_archive_in_the_releases_folder_and_github_vouches_for_it
    host = outfits
    archive = File.binread(preview)
    mirror = server("/m/v#{Fledge::VERSION}/#{KIT}" => [200, {}, File.binread(@pair.kit(@tested))], "/m/outfit-rb/builds/v0.5.3/#{PREVIEW}" => [200, {}, archive])

    assert_path_exists released(host, mirror: mirror.url("/m")).archive(LINUX)
    assert_equal ["#{FOLDER}/SHA256SUMS"], host.requests
  end

  def test_a_mirror_that_serves_other_bytes_is_refused
    host = outfits
    mirror = server("/v#{Fledge::VERSION}/#{KIT}" => [200, {}, File.binread(@pair.kit(@tested))], "/outfit-rb/builds/v0.5.3/#{PREVIEW}" => [200, {}, "other"])

    assert_includes refused(released(host, mirror: mirror.url(""))), "whose #{PREVIEW} has SHA-256 #{Digest::SHA256.hexdigest('other')}, but " \
      "outfit-rb/builds 0.5.3's SHA256SUMS lists #{Digest::SHA256.file(preview).hexdigest}. The mirror does not hold the file that was released"
  end

  # Whether the kit is checked says nothing of Outfit's archive.
  def test_a_folder_has_the_archive_in_the_releases_folder_and_it_is_checked_even_unchecked
    host = outfits
    path = File.join(@folder, "outfit-rb/builds/v0.5.3", PREVIEW)
    from = "#{host.url(FOLDER)}/#{PREVIEW}"

    assert_equal "FLEDGE_RUNTIME_DIR is #{@folder}, which has no outfit-rb/builds/v0.5.3/#{PREVIEW}: copy it there from #{from}.", refused(runtimes(host))
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, "other")

    assert_equal "FLEDGE_RUNTIME_DIR is #{@folder}, whose outfit-rb/builds/v0.5.3/#{PREVIEW} has SHA-256 #{Digest::SHA256.hexdigest('other')}, " \
      "not #{Digest::SHA256.file(preview).hexdigest}. Copy it again from #{from}.", refused(runtimes(host))
    FileUtils.cp(preview, path)
    runtime = runtimes(host).archive(LINUX)

    assert_equal runtime, runtimes(host).at_hand(LINUX)
    assert_equal ["#{FOLDER}/SHA256SUMS"], host.requests
  end

  # The release that this version was tested with is no choice of another
  # ruby: the kit says what its archive has to be, and nothing is read.
  def test_the_release_that_the_kit_was_tested_with_is_used_as_the_tested_one
    FileUtils.cp(@tested, @folder)
    chosen = Fledge::ChosenRuby.new(choice("1.0.0"))
    finder = runtimes(server, choice: choice("1.0.0")).with(opt_in: false, chosen:)

    runtime = finder.archive(LINUX)

    assert_equal [runtime, finder.kit(LINUX).ruby], [finder.at_hand(LINUX), finder.ruby(LINUX)]
    assert_includes text(runtime, "notices/NOTICES.txt"), "/v1.0.0/"
    assert_nil finder.choice(LINUX)
  end

  def test_a_ruby_that_the_kit_was_not_tested_with_is_a_choice
    assert_equal choice, runtimes(outfits).choice(LINUX)
    assert_nil Fledge::Runtimes.new(folder: @folder, unchecked: true).choice(LINUX)
  end

  # A gem for another platform compiles on this computer's ruby, which the
  # tested release always has.
  def test_a_computer_whose_ruby_the_release_has_compiles_for_another
    windows = Fledge::Platform.find("x64-mingw-ucrt")

    assert_nil runtimes(outfits).check_computer(LINUX, windows)
    assert_nil Fledge::Runtimes.new(folder: @folder, unchecked: true).check_computer(windows, LINUX)
  end

  def test_a_release_that_does_not_exist_is_refused
    host = server

    assert_equal "fledge.kdl chooses outfit-rb/builds 0.5.3, which is no release of Outfit's: could not download #{host.url(FOLDER)}/SHA256SUMS: 404 X. " \
      "Write the number of one that https://github.com/outfit-rb/builds/releases lists, as in ruby \"outfit-rb/builds\" release=\"1.0.2\".", refused(runtimes(host))
  end

  def test_an_archive_that_the_release_lists_and_does_not_have_is_refused
    host = outfits({}, sums: { PREVIEW => "0" * 64 })

    assert_equal "could not download #{host.url(FOLDER)}/#{PREVIEW}: 404 X. #{ADVICE}", refused(released(host))
  end

  # What SHA256SUMS lists says it, before an archive is downloaded.
  def test_a_release_without_the_platform_is_refused
    host = outfits({}, sums: { "ruby-4.1.0.macos.tar.gz" => "0" * 64, "ruby-4.1.0.x86_64_linux_optin.tar.gz" => "0" * 64, "ruby-4.1.0.x86_64_linux.spdx.json" => "0" * 64 })

    assert_equal "outfit-rb/builds 0.5.3, which fledge.kdl chooses, has no ruby for x86_64-linux. #{ADVICE}", refused(runtimes(host))
  end

  def test_a_ruby_of_another_line_is_refused
    host = outfits({}, sums: { "ruby-4.2.0-dev.x86_64_linux.tar.gz" => "0" * 64 })

    assert_equal "outfit-rb/builds 0.5.3, which fledge.kdl chooses, is Ruby 4.2.0-dev, and Fledge #{Fledge::VERSION} builds apps on Ruby 4.1 alone. " \
      "Choose a release that is Ruby 4.1, or use a Fledge whose apps run on that Ruby.", refused(runtimes(host))
    assert_equal ["#{FOLDER}/SHA256SUMS"], host.requests
  end

  def test_the_newest_ruby_of_the_line_is_taken_from_a_release_that_has_several
    older = "ruby-4.1.0-preview7.x86_64_linux.tar.gz"
    newer = "ruby-4.1.3.x86_64_linux.tar.gz"
    host = outfits({}, sums: { newer => "0" * 64, older => "1" * 64, "ruby-4.2.0.x86_64_linux.tar.gz" => "2" * 64 })

    assert_equal newer, runtimes(host).ruby(LINUX).name
  end

  # The app would say that it runs on glibc 2.28.
  def test_a_ruby_that_needs_a_newer_system_than_the_apps_say_is_refused_and_no_runtime_is_kept
    host = outfits({ PREVIEW => preview(bytes: Binaries.elf(needed: %w[libc.so.6], versions: %w[GLIBC_2.2.5 GLIBC_2.41])) })

    assert_equal "#{PREVIEW}, from Outfit's release v0.5.3, can't be used: it needs a newer glibc than 2.28, the oldest that apps on x86_64-linux's default runtime " \
      "support: lib/libruby.so.4.1.0 (2.41). #{ADVICE}", refused(released(host))
    assert_empty Dir.glob("**/fledge-runtime-*.tar.gz", base: @cache)
  end

  # Nothing in a ruby for musl or Windows says which system it needs, and
  # one with no such file is refused elsewhere.
  def test_a_ruby_whose_platform_records_no_oldest_system_is_not_held_to_one
    ruby = Fledge::RuntimeJoin::Ruby.new(url: OutfitPair.url("0.5.3"), sha256: "0" * 64, pinned_by: "", advice: "")
    stage = File.join(@dir, "stage")
    FileUtils.mkdir_p(stage)
    chosen = Fledge::ChosenRuby.new(choice)

    assert_nil chosen.check(ruby, Fledge::Platform.find("x86_64-linux-musl"), stage, opt_in: true)
    assert_raises(Fledge::Error) { chosen.check(ruby, LINUX, stage, opt_in: true) }
  end

  # Two projects on one ruby share its runtime unless one's apps say that
  # they need a newer macOS, which their ruby may need too.
  def test_a_mac_runtime_is_kept_for_the_macos_it_was_checked_for
    ruby = Fledge::RuntimeJoin::Ruby.new(url: OutfitPair.url("0.5.3"), sha256: "ab", pinned_by: "", advice: "")
    mac = Fledge::Platform.find("arm64-darwin")
    marks = [mac, mac.needing_macos("27.0"), Fledge::Platform.find("x64-mingw-ucrt")].map { |platform| Fledge::ChosenRuby.new(choice).mark(ruby, platform, opt_in: false) }

    assert_equal ["ab #{Fledge::Platform::MACOS_MINIMUM}", "ab 27.0", "ab"], marks
  end

  def icons(license)
    bill = @pair.outfit_bill(OutfitPair.url("0.5.3", PREVIEW), "lib/libruby.so.4.1.0")
    bill.fetch("packages") << { "SPDXID" => "SPDXRef-Icons", "name" => "icons", "licenseConcluded" => license }
    { "notices/sbom.spdx.json" => JSON.generate(bill) }
  end

  # Fledge's CI holds the ruby of a default runtime to Outfit's rulings, and
  # this is a ruby that it didn't see (ADR 111).
  def test_a_default_runtime_holds_only_what_outfit_rules_both
    host = outfits({ PREVIEW => preview(more: icons("LicenseRef-new")) })

    assert_equal "#{PREVIEW}, from Outfit's release v0.5.3, can't be used: it holds icons (LicenseRef-new), which Outfit doesn't rule \"both\". " \
      "#{ADVICE} A newer Fledge may know a ruling that Fledge #{Fledge::VERSION} doesn't.", refused(released(host))
  end

  def test_an_opt_in_runtime_takes_the_releases_opt_in_ruby
    name = "ruby-4.1.0-preview7.x86_64_linux_optin.tar.gz"
    tested = @pair.outfit(OutfitPair.url("1.0.0", "ruby-4.1.0.x86_64_linux_optin.tar.gz"))
    FileUtils.cp(@pair.kit(tested, OutfitPair.url("1.0.0", "ruby-4.1.0.x86_64_linux_optin.tar.gz")), File.join(@folder, Fledge::Runtimes.kit_name(LINUX, opt_in: true)))
    finder = runtimes(outfits({ PREVIEW => preview, name => preview(name, more: icons("LGPL-2.1-only")) }), opt_in: true)
    FileUtils.mkdir_p(File.join(@folder, "outfit-rb/builds/v0.5.3"))
    FileUtils.cp(preview(name, more: icons("LGPL-2.1-only")), File.join(@folder, "outfit-rb/builds/v0.5.3"))

    assert_includes finder.archive(LINUX), "x86_64-linux-optin"
    assert_equal name, finder.ruby(LINUX).name
  end
end
