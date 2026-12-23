# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/licensing_page"

# docs/reference/licensing.md from what runtime/audited.yml records of the
# runtimes, and the repository, with no runtime: so a change that would leave
# the page stale (Fledge's version, a word of runtime/licenses.yml, the
# generator's prose) fails here, before a push. Only a change to what a
# runtime holds leaves runtime/audited.yml behind, which CI's runs write
# from the real runtimes. test/integration/licensing_page_test.rb audits
# runtime archives.
class LicensingPageTest < Minitest::Test
  def self.component(id, name, license, files)
    { "id" => id, "name" => name, "license" => license, "files" => files, "source" => "notices/outfit/sources/#{name.downcase}/" }
  end

  def self.gmp(*files) = component("gmp", "GMP", "LGPL-3.0-or-later OR GPL-2.0-or-later", files)

  LIBXCRYPT = component("libxcrypt", "libxcrypt", "LGPL-2.1-or-later", ["lib/libcrypt.so.2"]).freeze
  GLIBC_START = component("glibc-start-aarch64", "glibc's start code", "LGPL-2.1-or-later", ["bin/ruby"]).merge("source" => "notices/outfit/sources/glibc/").freeze

  # What each platform's opt-in ruby holds in these tests, whatever Outfit's
  # latest release holds, so that no test fails when CI records another.
  OPT_IN = {
    "arm64-darwin" => [gmp("lib/libgmp.10.dylib")],
    "x86_64-linux" => [LIBXCRYPT, gmp("lib/libgmp.so.10")],
    "aarch64-linux" => [LIBXCRYPT, gmp("lib/libgmp.so.10"), GLIBC_START],
    "x86_64-linux-musl" => [gmp("lib/libgmp.so.10")],
    "aarch64-linux-musl" => [],
    "x64-mingw-ucrt" => [gmp("ruby/bin/libgmp-10.dll")],
    "aarch64-mingw-ucrt" => [],
    "ios" => [gmp("Frameworks/OutfittedRubyGMP.framework/OutfittedRubyGMP")],
    "android" => [gmp("lib/arm64-v8a/libgmp.so", "lib/x86_64/libgmp.so")],
  }.freeze

  def findings
    @findings ||= LicensingPage.load.to_h { |platform, found| [platform, found.with(outfit: { "default" => [], "optin" => OPT_IN.fetch(platform) })] }
  end

  # The findings with nothing opt-in only in the rubies of +platforms+.
  def bare(*platforms)
    platforms.reduce(findings) { |found, platform| found.merge(platform => found.fetch(platform).with(outfit: { "default" => [], "optin" => [] })) }
  end

  def page(found = findings, version: "9.8.7", map: LicenseAudit::MAP)
    LicensingPage.new(found, version:, map:)
  end

  def section(text, title)
    text[/^## #{Regexp.escape(title)}\n.*?(?=^## )/m].to_s
  end

  def linux(text)
    section(text, LicensingPage::TITLES.fetch("aarch64-linux"))
  end

  def windows(text)
    section(text, LicensingPage::TITLES.fetch("x64-mingw-ucrt"))
  end

  # The page from the map as the block changes it, in a file of its own.
  def with_map
    map = YAML.safe_load_file(LicenseAudit::MAP)
    yield map
    Dir.mktmpdir do |directory|
      path = File.join(directory, "licenses.yml")
      File.write(path, YAML.dump(map))
      return page(map: path).text
    end
  end

  def change(platform, **fields)
    findings.merge(platform => findings.fetch(platform).with(**fields))
  end

  def test_the_page_and_runtime_audited_yml_are_what_the_generator_writes
    LicensingPage.files(LicensingPage.load).each do |path, expected|
      committed = File.read(path)
      line = committed.lines.zip(expected.lines).index { |have, want| have != want }
      assert committed == expected, "#{path.delete_prefix("#{LicenseAudit::ROOT}/")} is stale from line #{line.to_i + 1}: " \
        "run mise x -- bundle exec rake licensing and commit what it writes"
    end
  end

  # Cutter writes a release's version into the one line of the page that
  # .config/cutter.yml declares, and runs no generator, so the page names
  # the version there alone, and VERSION everywhere else.
  def test_the_page_names_fledges_version_once_and_says_version_elsewhere
    text = page.text

    assert_includes text, "for Fledge 9.8.7, every third-party component"
    assert_equal 1, text.scan("9.8.7").size
    assert_includes linux(text), "`fledge-runtime-VERSION-aarch64-linux-optin-lgpl-sources.tar.gz`"
    refute_includes linux(text), "`fledge-runtime-VERSION-aarch64-linux-lgpl-sources.tar.gz`"
    assert_match(/^\| Fledge launcher and RubyGems defaults \| VERSION \| `MIT` \|/, linux(text))
    refute_includes text, Fledge::VERSION
  end

  def test_the_maps_words_for_a_component_reach_every_platform_that_holds_it
    text = with_map { |map| map.fetch("components").find { |entry| entry.fetch("id") == "gcc-runtime" }["ships"] = "a library of its own, renamed" }

    assert_includes linux(text), "| `GPL-3.0-or-later WITH GCC-exception-3.1` | a library of its own, renamed |"
    refute_includes section(text, LicensingPage::TITLES.fetch("arm64-darwin")), "renamed"
  end

  def test_a_component_the_runtime_lacks_has_no_row_and_one_newly_mapped_has_one
    lacking = windows(page(change("x64-mingw-ucrt", absent: [*findings.fetch("x64-mingw-ucrt").absent, "rcedit"])).text)
    mapped = windows(with_map do |map|
      rcedit = LicenseAudit.entries(map, "x64-mingw-ucrt").find { |entry| entry.fetch("id") == "rcedit" }
      map.fetch("components") << Marshal.load(Marshal.dump(rcedit)).merge("id" => "rcedit-new", "name" => "rcedit, newly mapped")
    end)

    refute_includes lacking, "| rcedit, which"
    assert_includes mapped, "| rcedit, newly mapped |"
  end

  def test_the_maps_correction_of_a_gems_license_wins_over_what_its_specification_declares
    name = findings.fetch("aarch64-linux").gems.keys.first
    text = with_map { |map| map.fetch("gems")[name] = { "license" => "MIT-0" } }

    assert_includes linux(text), "- `MIT-0`: #{name}\n"
  end

  def test_what_the_map_no_longer_asks_of_the_findings_drops_out_of_runtime_audited_yml
    found = findings.fetch("aarch64-linux")
    changed = change("aarch64-linux", absent: [*found.absent, "no-such-component"], files: found.files.merge("zlib" => ["lib/libz.so"]))

    assert_equal page.audited, page(changed).audited
  end

  def test_findings_that_lack_what_only_a_runtime_can_say_name_what_to_do
    found = findings.fetch("x86_64-linux")
    missing = [findings.except("android"), change("x86_64-linux", files: found.files.except("fledge"))]

    messages = missing.map { |each| assert_raises(RuntimeError) { page(each).text }.message }

    assert_includes messages[0], "runtime/audited.yml records no runtime for android"
    assert_includes messages[1], "runtime/audited.yml names no files of fledge on x86_64-linux"
    messages.each { |message| assert_includes message, "bundle exec rake \"licensing[DIR]\"" }
  end

  def lgpl_table(text)
    section(text, "Libraries under the LGPL").lines.grep(/^\| /).map { |line| line.strip.delete_prefix("|").delete_suffix("|").split("|").map(&:strip) }
  end

  # For each platform and each of its runtimes, the page says which
  # runtime contains each LGPL library and the folder of the app that holds
  # its source. On glibc Linux, whose rubies are Outfit's, only the opt-in
  # runtime contains libxcrypt, and on ARM64 glibc's start code, and Outfit's source for it is where the
  # runtime keeps Outfit's notices. Each musl Linux platform's opt-in
  # runtime contains libfuse, in AppImage's runtime.
  def test_the_lgpl_table_gives_each_runtimes_libraries_and_the_app_folder_of_their_source
    rows = lgpl_table(page.text)

    assert_equal %w[Platform Runtime Library License Where\ the\ app\ holds\ it Source\ in\ the\ app], rows.first
    %w[x86_64-linux aarch64-linux].each do |name|
      title = LicensingPage::TITLES.fetch(name)
      assert_includes rows, [title, "opt-in", "libxcrypt", "`LGPL-2.1-or-later`", "`lib/libcrypt.so.2`", "`notices/outfit/sources/libxcrypt/`"]
      assert_includes rows, [title, "opt-in", "libfuse", "`LGPL-2.1-only`", "linked into AppImage's runtime", "`notices/sources/libfuse/`"]
      refute rows.any? { |row| row.first(3) == [title, "default", "libfuse"] }, "#{name}'s default runtime has no AppImage runtime, so no libfuse"
      refute rows.any? { |row| row.first(3) == [title, "default", "libxcrypt"] }, "#{name}'s default runtime contains no libxcrypt"
    end
    assert_equal [[LicensingPage::TITLES.fetch("aarch64-linux"), "opt-in", "glibc's start code", "`LGPL-2.1-or-later`", "`launcher` and `bin/ruby`", "`notices/outfit/sources/glibc/`"]],
      rows.select { |row| row[2] == "glibc's start code" }
    files = {
      "arm64-darwin" => "lib/libgmp.10.dylib",
      "x86_64-linux" => "lib/libgmp.so.10",
      "x86_64-linux-musl" => "lib/libgmp.so.10",
      "x64-mingw-ucrt" => "ruby/bin/libgmp-10.dll",
      "ios" => "Frameworks/OutfittedRubyGMP.framework/OutfittedRubyGMP",
      "android" => "lib/arm64-v8a/libgmp.so` and `lib/x86_64/libgmp.so",
    }
    files.each do |name, file|
      assert_includes rows, [LicensingPage::TITLES.fetch(name), "opt-in", "GMP", "`LGPL-3.0-or-later OR GPL-2.0-or-later`", "`#{file}`", "`notices/outfit/sources/gmp/`"]
    end
    musl = %w[x86_64-linux-musl aarch64-linux-musl].map { |platform| LicensingPage::TITLES.fetch(platform) }
    musl.each do |title|
      assert_includes rows, [title, "opt-in", "libfuse", "`LGPL-2.1-only`", "linked into AppImage's runtime", "`notices/sources/libfuse/`"]
    end
    assert_equal %w[arm64-darwin x86_64-linux aarch64-linux x86_64-linux-musl aarch64-linux-musl x64-mingw-ucrt ios android].map { |name| LicensingPage::TITLES.fetch(name) },
      rows.drop(1).map(&:first).uniq
  end

  # The map says in which files of the app glibc's start code is (the
  # component's embedded files), and in which of them the page says it is.
  def test_the_page_says_glibcs_start_code_is_in_each_file_the_map_compiles_it_into
    map = YAML.safe_load_file(LicenseAudit::MAP)
    compiled = LicenseAudit.entries(map, "aarch64-linux").find { |entry| entry.fetch("id") == "glibc-start" }.fetch("embedded").flat_map { |embedded| embedded.fetch("files") }
    held = lgpl_table(page.text).find { |row| row[2] == "glibc's start code" }[4]

    assert_equal compiled.map { |file| "`#{file}`" }.join(" and "), held
  end

  def test_the_lgpl_section_no_longer_puts_every_libraries_source_in_one_folder
    lgpl = section(page.text, "Libraries under the LGPL")

    refute_includes lgpl, "into every app, in `notices/sources/libxcrypt/`"
    assert_includes lgpl, "the folder the table above gives for the runtime"
  end

  def test_a_platforms_section_says_which_runtime_contains_which_library
    text = page.text
    more = {
      "x86_64-linux" => ", libxcrypt (`lib/libcrypt.so.2`), and GMP (`lib/libgmp.so.10`)",
      "aarch64-linux" => ", libxcrypt (`lib/libcrypt.so.2`), GMP (`lib/libgmp.so.10`), and glibc's start code (`launcher` and `bin/ruby`)",
    }
    more.each do |name, opt_in|
      section = section(text, LicensingPage::TITLES.fetch(name))

      assert_includes section, "The default runtime contains none; " \
        "the opt-in runtime contains libfuse (linked into AppImage's runtime)#{opt_in}."
      refute_includes section, "AppImage's type 2 runtime", "the table lists the default runtime's components, and AppImage's runtime is the opt-in runtime's"
      assert_includes section, "`fledge-runtime-VERSION-#{name}-optin-lgpl-sources.tar.gz`"
    end
    darwin = section(text, LicensingPage::TITLES.fetch("arm64-darwin"))
    assert_includes darwin, "The default runtime contains none; the opt-in runtime contains GMP (`lib/libgmp.10.dylib`)."
    assert_includes darwin, "Outfit's release publishes the source of what its ruby holds."
    refute_includes darwin, "Fledge's release publishes"
    assert_includes section(text, LicensingPage::TITLES.fetch("aarch64-mingw-ucrt")), "no LGPL library ships on this platform"
  end

  # An app for a phone runs only signed, and holds the library in its APK or
  # in a framework, so the page says what replacing one takes there while a
  # phone's runtime holds one.
  def test_a_phones_library_has_its_place_in_the_app_and_what_replacing_it_takes
    text = page.text
    lgpl = section(text, "Libraries under the LGPL")

    assert_includes section(text, LicensingPage::TITLES.fetch("ios")), "The default runtime contains none; the opt-in runtime contains GMP (`Frameworks/OutfittedRubyGMP.framework/OutfittedRubyGMP`)."
    assert_includes section(text, LicensingPage::TITLES.fetch("android")), "the opt-in runtime contains GMP (`lib/arm64-v8a/libgmp.so` and `lib/x86_64/libgmp.so`)."
    assert_includes lgpl, "### A library in an app for iOS or Android"
    refute_includes section(text, "On iOS and Android"), "None is under the LGPL"
    refute_includes page(bare("ios", "android")).text, "### A library in an app for iOS or Android"
  end

  # A platform whose opt-in runtime holds no component Outfit rules
  # "opt-in only" comes from the audit's findings, not from a list of names.
  def test_the_opt_in_choice_names_each_platform_whose_opt_in_runtime_holds_nothing_that_asks_more_than_a_notice
    choice = section(page(bare("ios", "android")).text, "What each choice of `accept-additional-license-obligations` adds")[/\*\*What it puts in an app:\*\* the opt-in.*$/]
    titles = %w[ios android].map { |name| LicensingPage::TITLES.fetch(name) }

    assert_includes choice, "The opt-in runtime of #{titles[0]} and #{titles[1]} contains no component that asks more than a notice"
    assert_includes choice, "On #{LicensingPage::TITLES.fetch('arm64-darwin')}: GMP (LGPL-3.0-or-later OR GPL-2.0-or-later)."
    refute_includes choice, "have no opt-in runtime"
    refute_includes choice, "builds there on the default runtime"
  end

  # The page names each library Outfit's SBOMs show its opt-in rubies
  # holding, so nothing sends the reader to Outfit's notices for more.
  def test_the_opt_in_choice_sends_the_reader_to_no_further_opt_in_code
    choice = section(page.text, "What each choice of `accept-additional-license-obligations` adds")[/\*\*What it puts in an app:\*\* the opt-in.*$/]

    refute_includes choice, "holds more code"
  end

  # The opt-in choice's last sentence, on the platforms whose opt-in runtime
  # asks nothing more, is there only when such a platform is.
  def test_no_line_of_the_page_ends_with_a_space
    [page, page(bare("ios", "android"))].each { |written| assert_empty written.text.lines(chomp: true).grep(/ \z/) }
  end

  # Markdown joins two lines with no blank line between them into one
  # paragraph, which would run the two answers of a choice together.
  def test_each_choice_keeps_its_two_answers_in_paragraphs_of_their_own
    choices = section(page.text, "What each choice of `accept-additional-license-obligations` adds")

    assert_equal 3, choices.scan(/^\*\*What it puts in an app:\*\*.*\n\n\*\*Who answers for it:\*\*/).size
  end

  # +platform+'s findings with its opt-in ruby's component +id+ changed as
  # +fields+ say.
  def component(platform, id, **fields)
    outfit = findings.fetch(platform).outfit
    changed = outfit.fetch("optin").map { |each| (each.fetch("id") == id) ? each.merge(fields.transform_keys(&:to_s)) : each }
    change(platform, outfit: outfit.merge("optin" => changed))
  end

  # Where each library's source is, and which files hold it, come from
  # what runtime/audited.yml records of Outfit's SBOM, so a release of
  # Outfit's that moves them moves the page's answer with it.
  def test_the_page_takes_a_librarys_files_and_source_from_the_findings
    found = component("x86_64-linux", "gmp", files: ["lib/elsewhere/libgmp.so.11"], source: "notices/outfit/elsewhere/gmp/")

    assert_includes lgpl_table(page(found).text), [
      LicensingPage::TITLES.fetch("x86_64-linux"),
      "opt-in",
      "GMP",
      "`LGPL-3.0-or-later OR GPL-2.0-or-later`",
      "`lib/elsewhere/libgmp.so.11`",
      "`notices/outfit/elsewhere/gmp/`",
]
  end

  # The LGPL-3.0, which GMP may be taken under, asks other things than the
  # LGPL-2.1, so its text names them, and no other library's.
  def test_each_license_has_a_text_of_its_own_that_names_the_libraries_under_it
    lgpl = section(page.text, "Libraries under the LGPL")
    three = lgpl[/^### GMP .*?(?=^### |\z)/m].to_s

    assert_includes three, "### GMP (LGPL-3.0-or-later OR GPL-2.0-or-later)"
    ["(section 4(a))", "(section 4(b))", "(section 4(c))", "(4(d)(1))", "section 4(e)"].each { |cited| assert_includes three, cited }
    assert_includes lgpl, "### libxcrypt (LGPL-2.1-or-later)"
    assert_includes lgpl, "### glibc's start code (LGPL-2.1-or-later)"
  end

  def test_a_text_leaves_the_page_with_the_last_library_it_is_for
    without = findings.transform_values do |found|
      found.with(outfit: found.outfit.transform_values { |list| list.reject { |each| each.fetch("id") == "gmp" } })
    end

    refute_includes page(without).text, "### GMP"
    refute_includes page(without).text, "`lib/libgmp.so.10`"
  end

  def test_a_library_under_a_license_the_page_has_no_text_for_stops_the_page
    message = assert_raises(RuntimeError) { page(component("x86_64-linux", "gmp", license: "MPL-2.0")).text }.message

    assert_includes message, "Fledge has no text for what MPL-2.0 asks of an app's developer, which GMP on x86_64-linux is under"
  end

  # An LGPL library compiled into a program asks that whoever gets the app
  # can link the program again, which only glibc's start code has a text for.
  def test_a_library_compiled_into_a_program_that_the_page_has_no_text_for_stops_the_page
    assert_raises(RuntimeError) { page(component("x86_64-linux", "gmp", files: ["bin/ruby"])).text }
  end

  def test_a_component_the_maps_outfit_lgpl_names_and_the_findings_lack_is_refused_as_stale
    message = assert_raises(RuntimeError) do
      with_map { |map| map.fetch("outfit_lgpl").fetch("aarch64-linux").fetch("optin")["no-such-component"] = {} }
    end.message

    assert_includes message, "records no component no-such-component on aarch64-linux"
  end

  # Outfit's ruby is in a phone's runtime as in a desktop's, with its notices
  # and SBOM in notices/outfit/ (OutfitArchive), so no sentence of the page
  # limits Outfit's to the desktops.
  def test_the_page_says_outfits_ruby_and_notices_are_in_every_platforms_runtime
    text = page.text

    assert_includes text, "The ruby is Outfit's on every platform, and Outfit's own `notices/outfit/NOTICES.txt`"
    assert_includes text, "except every runtime's `notices/outfit/`, which Outfit writes"
    refute_includes text, "on a desktop `notices/outfit/"
    refute_includes text, "On a desktop, the ruby"
  end

  # The release publishes NSIS's source beside each runtime of each Windows
  # platform (RuntimeBuilder.release_assets), as the source bundle's name
  # says, which the LGPL's libraries' bundles share.
  def test_the_page_names_every_bundle_that_holds_nsiss_source_and_says_nsis_is_not_lgpl
    installers = section(page.text, "On every platform")[/\*\*A windowed app's installers\*\*.*$/].to_s
    bundles = %w[x64-mingw-ucrt aarch64-mingw-ucrt].product(["", "-optin"]).map { |platform, optin| "`fledge-runtime-VERSION-#{platform}#{optin}-lgpl-sources.tar.gz`" }

    bundles.each { |bundle| assert_includes installers, bundle }
    assert_equal bundles.size, installers.scan(/`fledge-runtime-VERSION-[\w-]+-lgpl-sources\.tar\.gz`/).size
    assert_includes installers, "NSIS is under `Zlib AND bzip2-1.0.6 AND CPL-1.0`, not the LGPL"
  end

  # iOS packages Fledge's library as a framework in an XCFramework and
  # Android as libraries in an AAR, so each phone's table names only its
  # own packaging.
  def test_each_phones_table_names_only_that_phones_packaging
    text = page.text
    ios = section(text, LicensingPage::TITLES.fetch("ios"))
    android = section(text, LicensingPage::TITLES.fetch("android"))

    assert_includes ios, "FledgeRuby.framework"
    assert_includes ios, "in each slice of Outfit's XCFramework"
    %w[libfledgeruby FledgeRuby.aar org.setdef].each { |android_only| refute_includes ios, android_only }
    assert_includes android, "libfledgeruby.so"
    refute_includes android, "XCFramework"
    refute_includes android, "FledgeRuby.framework"
  end

  # Outfit's notices list the components of Outfit's ruby, so a
  # platform whose ruby is Outfit's says the table lists Fledge's
  # additions alone.
  # Outfit's rubies lack rdoc's Silk icons, so its license there names no
  # CC-BY, as Outfit's SBOM says.
  def test_a_gems_license_is_the_one_outfits_sbom_gives
    linux = section(page.text, LicensingPage::TITLES.fetch("x86_64-linux"))

    assert_includes linux, "- `Ruby AND BSD-3-Clause AND MIT AND OFL-1.1`: rdoc"
    refute_includes page.text, "CC-BY-2.5`: rdoc"
  end

  def test_a_platform_on_outfits_ruby_says_its_ruby_is_outfits
    text = page.text

    [*Fledge::Platform.names, "android", "ios"].each do |name|
      assert_includes section(text, LicensingPage::TITLES.fetch(name)), "The ruby in this platform's runtimes is [Outfit](https://github.com/outfit-rb)'s"
    end
  end
end
