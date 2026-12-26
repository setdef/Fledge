# frozen_string_literal: true

require "zip"
require_relative "test_helper"
require_relative "support/binaries"
require_relative "../tasks/pin_check"

# The checks the pin watch makes of a move before it commits it.
class PinCheckTest < Minitest::Test
  OLD = "https://example.com/libffi-3.5.2.tar.gz"
  NEW = "https://example.com/libffi-3.8.1.tar.gz"

  # A cache that serves each URL of +good+ and refuses every other, as
  # DownloadCache refuses a file whose SHA-256 is not the pin's.
  class Cache
    attr_reader :asked

    def initialize(*good)
      @good = good
      @asked = []
    end

    def fetch(url, sha256)
      @asked << url
      raise Fledge::Error, "the SHA-256 of #{url} is not #{sha256}" unless @good.include?(url)

      "/cache/#{sha256}"
    end
  end

  def sources(url, sha256) = "mobile:\n  libffi:\n    version: r30\n    url: #{url}\n    sha256: #{sha256}\nmusl:\n  libffi:\n    url: #{url}\n    sha256: #{sha256}\nother:\n  url: #{OLD}\n  sha256: aa\n"

  def licenses(version) = "components:\n  - id: libffi-mobile\n    version: #{version}\n"

  def check(cache, licensed: "3.8.1", entry: { "pins" => ["mobile.libffi"], "licenses" => ["libffi-mobile"] })
    before = { "runtime/sources.yml" => sources(OLD, "aa"), "runtime/licenses.yml" => licenses("3.5.2") }
    after = { "runtime/sources.yml" => sources(NEW, "bb"), "runtime/licenses.yml" => licenses(licensed) }
    PinCheck.new(before:, after:, entry:, cache:).problems("3.8.1")
  end

  def test_a_move_whose_new_files_match_and_whose_licenses_name_it_passes
    cache = Cache.new(NEW)

    assert_empty check(cache)
    assert_equal [NEW], cache.asked, "only the files the move put in the pins are downloaded, each once"
  end

  def test_a_new_file_that_does_not_match_its_sha256_fails
    assert_match(/\A#{Regexp.escape(NEW)} is not the file whose SHA-256 the pin records as bb/, check(Cache.new).join)
  end

  def test_an_entry_of_the_license_map_that_does_not_name_the_new_release_fails
    assert_equal ["runtime/licenses.yml's libffi-mobile does not name 3.8.1"], check(Cache.new(NEW), licensed: "3.5.2")
    assert_equal ["runtime/licenses.yml has no entry libffi-musl"],
      check(Cache.new(NEW), entry: { "pins" => ["mobile.libffi"], "licenses" => ["libffi-mobile", "libffi-musl"] })
  end

  # An Alpine package's entries name its upstream version, without the
  # build number apk adds.
  def test_an_entry_of_an_alpine_package_names_its_upstream_version
    entry = { "pins" => ["mobile.libffi"], "package" => "libffi", "licenses" => ["libffi-mobile"] }
    before = { "runtime/sources.yml" => sources(OLD, "aa"), "runtime/licenses.yml" => licenses("3.5.2") }
    after = { "runtime/sources.yml" => sources(NEW, "bb"), "runtime/licenses.yml" => licenses("3.8.1") }

    assert_empty PinCheck.new(before:, after:, entry:, cache: Cache.new(NEW)).problems("3.8.1-r2")
  end

  # A set of Debian packages names each file by its path below its
  # platform's archive, and each new file is downloaded and checked.
  def test_each_new_file_of_a_set_of_debian_packages_is_checked_below_its_platforms_archive
    debs = lambda do |file, sha256|
      "debs:\n  version: \"2026-12-05\"\n  archives:\n    aarch64-linux: https://ports.ubuntu.com/ubuntu-ports\n  packages:\n" \
        "    aarch64-linux:\n      pool/main/m/make/make_4.3-4.1build1_arm64.deb: #{'a' * 64}\n      pool/main/g/glibc/#{file}: #{sha256}\n"
    end
    before = { "runtime/sources.yml" => debs.call("libc6_2.35-0ubuntu3.19_arm64.deb", "b" * 64), "runtime/licenses.yml" => licenses("2.0") }
    after = { "runtime/sources.yml" => debs.call("libc6_2.35-0ubuntu3.20_arm64.deb", "c" * 64), "runtime/licenses.yml" => licenses("2.0") }
    url = "https://ports.ubuntu.com/ubuntu-ports/pool/main/g/glibc/libc6_2.35-0ubuntu3.20_arm64.deb"
    cache = Cache.new

    assert_equal ["#{url} is not the file whose SHA-256 the pin records as #{'c' * 64}: the SHA-256 of #{url} is not #{'c' * 64}"],
      PinCheck.new(before:, after:, entry: { "pins" => ["debs"], "suites" => ["jammy"] }, cache:).problems("2026-12-09")
    assert_equal [url], cache.asked
  end

  # The runtime/sources.yml that pins, in the folder +dir+, an archive of
  # each ruby of +rubies+, by [platform, kind], with its files.
  def outfit_sources(dir, rubies)
    platforms = rubies.each_with_object({}) do |((platform, kind), files), pins|
      folder = File.join(dir, "ruby-#{platform}-#{kind}")
      files.each do |path, bytes|
        FileUtils.mkdir_p(File.dirname(File.join(folder, path)))
        File.binwrite(File.join(folder, path), bytes)
      end
      Fledge::Archive.pack(folder, to: "#{folder}.tar.gz")
      (pins[platform] ||= {})[kind] = { "url" => "#{folder}.tar.gz", "sha256" => "#{platform} #{kind}" }
    end
    YAML.dump("outfit" => { "platforms" => platforms })
  end

  # The problems of a move from +before+ to +after+, each as rubies of
  # #outfit_sources, with a cache that finds each archive where its URL says.
  def check_rubies(after, before: {})
    Dir.mktmpdir do |dir|
      cache = Object.new.tap { |files| files.define_singleton_method(:fetch) { |url, _sha256| url } }
      texts = [before, after].map { |rubies| { "runtime/sources.yml" => outfit_sources(dir, rubies), "runtime/licenses.yml" => licenses("1") } }
      PinCheck.new(before: texts.first, after: texts.last, entry: { "pins" => ["outfit"] }, cache:).problems("0.2.6")
        .map { |problem| problem.delete_prefix("#{dir}/") }
    end
  end

  # A release says nowhere in its listing that its rubies need a newer
  # glibc, and a runtime built from one fails only in CI, so each Linux
  # ruby is held to its runtime's floor before the move is committed.
  def test_a_linux_ruby_that_needs_a_newer_glibc_than_its_runtimes_floor_fails_naming_its_files
    late = Binaries.elf(cpu: "aarch64", needed: %w[libc.so.6], versions: %w[GLIBC_2.17 GLIBC_2.41])
    old = Binaries.elf(cpu: "aarch64", needed: %w[libstdc++.so.6 libc.so.6], versions: %w[GLIBCXX_3.4.29 GLIBC_2.17])
    found = check_rubies({
      ["aarch64-linux", "default"] => { "lib/libruby.so.4.1.0" => late, "bin/ruby" => old, "lib/ruby/set.rb" => "class Set; end\n" },
      ["aarch64-linux", "optin"] => { "lib/libruby.so.4.1.0" => old },
      ["x64-mingw-ucrt", "default"] => { "bin/ruby.exe" => "never read" },
    })
    floor = Fledge::Platform.find("aarch64-linux").linux_floor(opt_in: false).glibc

    assert_equal [
"ruby-aarch64-linux-default.tar.gz needs a newer glibc than #{floor}, the oldest that apps on aarch64-linux's default runtime support: " \
  "ruby-aarch64-linux-default/lib/libruby.so.4.1.0 (2.41). Raising Fledge::Platform::LINUX_FLOORS is a breaking change, " \
  "which a person makes, with its image in runtime/sources.yml's manylinux pin, before this move",
], found
  end

  # musl's symbols have no versions, so only what a ruby takes shows that
  # it needs a newer musl.
  def test_a_musl_ruby_that_needs_a_newer_musl_than_the_apps_support_fails_naming_what_it_takes
    late = Binaries.elf(imports: %w[renameat2 statx])
    found = check_rubies({ ["x86_64-linux-musl", "default"] => { "lib/libruby.so.4.1.0" => late } })
    musl = Fledge::Platform::MUSL_MINIMUM

    assert_equal [
"ruby-x86_64-linux-musl-default.tar.gz needs a newer musl than #{musl}, the oldest that apps on x86_64-linux-musl's default runtime support: " \
  "ruby-x86_64-linux-musl-default/lib/libruby.so.4.1.0 (renameat2). Raising Fledge::Platform::MUSL_MINIMUM is a breaking change, " \
  "which a person makes, with a list of that musl's symbols in lib/fledge/ and every other place that gives it, before this move",
], found
  end

  # An Android library as a zip, whose manifest gives +api+ as the oldest
  # API level an app that takes it may run on, or none when it is nil.
  def aar(api)
    sdk = %(<uses-sdk android:minSdkVersion="#{api}" />) if api
    Zip::OutputStream.write_buffer do |zip|
      zip.put_next_entry("AndroidManifest.xml")
      zip.write(%(<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="ruby">#{sdk}</manifest>\n))
    end.string
  end

  # Gradle refuses an app whose minSdk is older than its library's, which
  # only the build of an Android app shows, in CI.
  def test_an_android_ruby_whose_aar_needs_a_newer_api_than_the_apps_support_fails
    api = Fledge::OldestSystem::ANDROID_API
    found = check_rubies({
      ["android", "default"] => { "OutfittedRuby.aar" => aar(api + 1) },
      ["android", "optin"] => { "OutfittedRuby.aar" => aar(api) },
    })

    assert_equal [
"ruby-android-default.tar.gz needs a newer Android API than #{api}, the oldest that apps on android's default runtime support: " \
  "ruby-android-default/OutfittedRuby.aar (#{api + 1}). Raising Fledge::OldestSystem::ANDROID_API is a breaking change, " \
  "which a person makes, with every other place that gives it, before this move",
], found
  end

  # Gradle takes an AAR whose manifest gives no oldest API level in an app
  # of any, as it took Outfit's 0.3.10; a ruby with no AAR is no such ruby.
  def test_an_android_ruby_passes_when_its_aar_names_no_api_and_fails_with_no_aar
    assert_empty check_rubies({ ["android", "default"] => { "OutfittedRuby.aar" => aar(nil) } })
    assert_equal ["ruby-android-default.tar.gz has no AAR that could be read, so nothing shows which Android API it needs"],
      check_rubies({ ["android", "default"] => { "outfit.links" => "libruby\n" } })
  end

  def test_an_ios_ruby_that_needs_a_newer_ios_than_the_apps_support_fails
    found = check_rubies({
      ["ios", "default"] => {
        "OutfittedRuby.xcframework/ios-arm64/lib/libruby.dylib" => Binaries.macho(minos: "17.0", platform: "ios"),
        "OutfittedRuby.xcframework/ios-arm64/lib/libgmp.dylib" => Binaries.macho(minos: Fledge::OldestSystem::IOS, platform: "ios"),
      },
      ["ios", "optin"] => { "OutfittedRuby.xcframework/ios-arm64/lib/libruby.dylib" => Binaries.macho(minos: Fledge::OldestSystem::IOS, platform: "ios") },
    })

    assert_equal 1, found.size
    assert_includes found.first, "ruby-ios-default.tar.gz needs a newer iOS than #{Fledge::OldestSystem::IOS}, the oldest that apps on ios's default runtime support"
    assert_includes found.first, ": ruby-ios-default/OutfittedRuby.xcframework/ios-arm64/lib/libruby.dylib (17.0). "
  end

  def test_a_mac_ruby_that_needs_a_newer_macos_than_the_apps_support_fails
    found = check_rubies({
      ["arm64-darwin", "default"] => { "lib/libruby.4.1.dylib" => Binaries.macho(minos: "27.0"), "bin/ruby" => Binaries.macho(minos: "15.0") },
      ["arm64-darwin", "optin"] => { "bin/ruby" => Binaries.macho(minos: "15.0") },
    })

    assert_equal 1, found.size
    assert_includes found.first, "ruby-arm64-darwin-default.tar.gz needs a newer macOS than #{Fledge::Platform::MACOS_MINIMUM}, the oldest that apps on arm64-darwin's default runtime support"
    assert_includes found.first, ": ruby-arm64-darwin-default/lib/libruby.4.1.dylib (27.0). "
  end

  # A ruby whose files say nothing of the system they need proves nothing,
  # so it stops the move as one that needs a newer system does.
  def test_a_phones_or_a_macs_ruby_with_no_file_that_could_be_read_fails
    mac, phone = check_rubies({ ["arm64-darwin", "default"] => { "bin/ruby" => "#!/bin/sh\n" }, ["ios", "default"] => { "outfit.links" => "libruby\n" } })

    assert_equal "ruby-arm64-darwin-default.tar.gz has no Mach-O file that could be read, so nothing shows which macOS it needs", mac
    assert_equal "ruby-ios-default.tar.gz has no Mach-O file that could be read, so nothing shows which iOS it needs", phone
  end

  def test_a_linux_ruby_the_move_leaves_as_it_was_is_not_read_again
    rubies = { ["x86_64-linux", "optin"] => { "bin/ruby" => "not read" } }

    assert_empty check_rubies(rubies, before: rubies)
  end

  # objdump says nothing of a file for a processor it wasn't built for,
  # which would pass for a ruby that needs no glibc.
  def test_a_linux_ruby_none_of_whose_files_could_be_read_fails
    assert_equal ["ruby-x86_64-linux-default.tar.gz has no ELF file that could be read, so nothing shows which glibc it needs"],
      check_rubies({ ["x86_64-linux", "default"] => { "bin/ruby" => "#!/bin/sh\n" } })
  end

  # The problems of a move of Outfit's builder to an archive whose
  # tasks/ruby_spec/exceptions.yml is +set+.
  def check_builder(set)
    Dir.mktmpdir do |dir|
      builder = File.join(dir, "build-tools")
      FileUtils.mkdir_p(File.join(builder, "tasks", "ruby_spec"))
      File.write(File.join(builder, "tasks", "ruby_spec", "exceptions.yml"), set)
      Fledge::Archive.pack(builder, to: "#{builder}.tar.gz")
      texts = ["before", "#{builder}.tar.gz"].map do |url|
        { "runtime/sources.yml" => YAML.dump("outfit-build-tools" => { "url" => url, "sha256" => "ab", "revision" => "5bd945b210c2" }), "runtime/licenses.yml" => licenses("1") }
      end
      cache = Object.new.tap { |files| files.define_singleton_method(:fetch) { |url, _sha256| url } }
      entry = { "pins" => ["outfit"], "build_tools" => { "pin" => "outfit-build-tools" } }
      PinCheck.new(before: texts.first, after: texts.last, entry:, cache:).problems("0.2.6")
    end
  end

  # The ruby/spec check reads Outfit's set from a file of the builder,
  # which a release of the builder can change, so a move to a builder it
  # can't read stops before it reaches trunk.
  def test_a_builder_whose_set_the_ruby_spec_check_cannot_read_fails_saying_why
    found = check_builder("exceptions: []\n")

    assert_equal 1, found.size
    assert_includes found.first, "Outfit's set at build-tools 5bd945b210c2 can't be read"
  end

  def test_a_builder_whose_set_the_ruby_spec_check_reads_passes
    group = { "platforms" => %w[ios android linux-musl], "examples" => {} }

    assert_empty check_builder(YAML.dump([{ "exceptions" => [group] }]))
  end

  # The NDK's entries name the release its pins carry beside the
  # revision the watch compares.
  def test_an_entry_of_a_release_names_the_release_the_pin_now_carries
    entry = { "pins" => ["mobile.libffi"], "release" => { "field" => "version", "licenses" => ["libffi-mobile"] } }

    assert_equal ["runtime/licenses.yml's libffi-mobile does not name r30"], check(Cache.new(NEW), entry:)
  end

  # Gradle refuses any artifact its verification metadata has no entry
  # for, and only a run on each system can seed that metadata.
  def test_a_release_the_verification_metadata_has_no_entry_for_fails
    metadata = -> (version) { %(<component group="com.android.tools.build" name="gradle" version="#{version}">\n) }
    entry = { "pins" => ["mobile.libffi"], "verified" => { "gradle/verification-metadata.xml" => ["com.android.tools.build:gradle", "com.android:signflinger"] } }
    before = { "runtime/sources.yml" => sources(OLD, "aa"), "runtime/licenses.yml" => licenses("3.5.2") }
    after = -> (version) { { "runtime/sources.yml" => sources(OLD, "aa"), "runtime/licenses.yml" => licenses("3.5.2"), "gradle/verification-metadata.xml" => metadata.call(version) } }

    problems = PinCheck.new(before:, after: after.call("3.8.0"), entry:, cache: Cache.new).problems("3.8.1")
    assert_equal 2, problems.size
    assert_match(%r{\Agradle/verification-metadata.xml has no entry for com.android.tools.build:gradle 3.8.1: seed it on Linux, macOS, and Windows}, problems.first)
    assert_match(/com.android:signflinger 3.8.1/, problems.last)

    problems = PinCheck.new(before:, after: after.call("3.8.1"), entry:, cache: Cache.new).problems("3.8.1")
    assert_equal ["gradle/verification-metadata.xml has no entry for com.android:signflinger 3.8.1: seed it on Linux, macOS, and Windows with `ruby tasks/gradle_dependencies.rb seed STORE --write`, and land that before the move"], problems
  end

  # A checkout of +files+, committed, in which the block makes the move.
  def checkout(files)
    Dir.mktmpdir do |root|
      git = -> (*args) { assert system("git", *args, chdir: root, out: File::NULL, err: File::NULL), "git #{args.join(' ')}" }
      git.call("init", "-q")
      files.each do |path, text|
        FileUtils.mkdir_p(File.dirname(File.join(root, path)))
        File.write(File.join(root, path), text)
      end
      git.call("add", "--all")
      git.call("-c", "user.name=Test", "-c", "user.email=test@example.com", "commit", "-q", "-m", "before")
      yield root
    end
  end

  # The pin watch runs the check on its checkout, the move made and not
  # committed, so what HEAD commits is the pins before the move.
  def test_the_check_of_a_checkout_holds_the_move_it_holds_to_what_head_commits
    files = { "runtime/sources.yml" => sources(OLD, "aa"), ".config/ci-pins.yml" => "mise:\n  version: 1\n", "runtime/licenses.yml" => licenses("3.5.2") }
    checkout(files) do |root|
      File.write(File.join(root, "runtime/sources.yml"), sources(NEW, "bb"))
      File.write(File.join(root, "runtime/licenses.yml"), licenses("3.8.1"))
      cache = Cache.new(NEW)

      assert_empty PinCheck.of(root, { "pins" => ["mobile.libffi"], "licenses" => ["libffi-mobile"] }, cache:).problems("3.8.1")
      assert_equal [NEW], cache.asked
    end
  end

  # Pins.load reads each file of Pins::FILES the checkout has, and so
  # does the check, which the pin watch runs on every move.
  def test_the_check_of_a_checkout_without_a_file_of_pins_reads_the_others
    checkout("runtime/sources.yml" => sources(OLD, "aa"), "runtime/licenses.yml" => licenses("3.5.2")) do |root|
      File.write(File.join(root, "runtime/sources.yml"), sources(NEW, "bb"))
      File.write(File.join(root, "runtime/licenses.yml"), licenses("3.8.1"))

      assert_empty PinCheck.of(root, { "pins" => ["mobile.libffi"], "licenses" => ["libffi-mobile"] }, cache: Cache.new(NEW)).problems("3.8.1")
    end
  end
end
