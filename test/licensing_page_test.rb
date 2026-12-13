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
  def findings
    @findings ||= LicensingPage.load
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
    LicensingPage.files(findings).each do |path, expected|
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
    assert_includes linux(text), "`fledge-runtime-VERSION-aarch64-linux-lgpl-sources.tar.gz`"
    assert_match(/^\| Fledge launcher and RubyGems defaults \| VERSION \| `MIT` \|/, linux(text))
    refute_includes text, Fledge::VERSION
  end

  def test_the_maps_words_for_a_component_reach_every_platform_that_holds_it
    text = with_map { |map| map.fetch("components").find { |entry| entry.fetch("id") == "libxcrypt" }["ships"] = "a library of its own, renamed" }

    assert_includes linux(text), "| `LGPL-2.1-or-later` | a library of its own, renamed |"
    refute_includes section(text, LicensingPage::TITLES.fetch("arm64-darwin")), "renamed"
  end

  def test_a_component_the_runtime_lacks_has_no_row_and_one_newly_mapped_has_one
    lacking = linux(page(change("aarch64-linux", absent: [*findings.fetch("aarch64-linux").absent, "zlib-fledge"])).text)
    mapped = linux(with_map do |map|
      sources = YAML.safe_load_file(File.expand_path("../runtime/sources.yml", __dir__))
      zlib = LicenseAudit.entries(map, sources, "aarch64-linux").find { |entry| entry.fetch("id") == "zlib-fledge" }
      map.fetch("components") << Marshal.load(Marshal.dump(zlib)).merge("id" => "zlib-new", "name" => "zlib, newly mapped")
    end)

    refute_includes lacking, "| zlib, compiled into"
    assert_includes mapped, "| zlib, newly mapped |"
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
    found = findings.fetch("aarch64-linux")
    missing = [findings.except("android"), change("aarch64-linux", files: found.files.except("libxcrypt"))]

    messages = missing.map { |each| assert_raises(RuntimeError) { page(each).text }.message }

    assert_includes messages[0], "runtime/audited.yml records no runtime for android"
    assert_includes messages[1], "runtime/audited.yml names no files of libxcrypt on aarch64-linux"
    messages.each { |message| assert_includes message, "bundle exec rake \"licensing[DIR]\"" }
  end

  def lgpl_table(text)
    section(text, "Libraries under the LGPL").lines.grep(/^\| /).map { |line| line.strip.delete_prefix("|").delete_suffix("|").split("|").map(&:strip) }
  end

  # For each platform and each of its runtimes, the page says which
  # runtime contains each LGPL library and the folder of the app that holds
  # its source. On x86_64 Linux, whose rubies are Outfit's, only the
  # copyleft runtime contains libxcrypt, and Outfit's source for it is
  # where the runtime keeps Outfit's notices.
  def test_the_lgpl_table_gives_each_runtimes_libraries_and_the_app_folder_of_their_source
    rows = lgpl_table(page.text)
    x86 = LicensingPage::TITLES.fetch("x86_64-linux")
    arm = LicensingPage::TITLES.fetch("aarch64-linux")

    assert_equal %w[Platform Runtime Library License Where\ the\ app\ holds\ it Source\ in\ the\ app], rows.first
    assert_includes rows, [x86, "copyleft", "libxcrypt", "`LGPL-2.1-or-later`", "`lib/libcrypt.so.2`", "`notices/outfit/sources/libxcrypt/`"]
    assert_includes rows, [x86, "copyleft", "libfuse", "`LGPL-2.1-only`", "linked into AppImage's runtime", "`notices/sources/libfuse/`"]
    assert_includes rows, [x86, "default", "libfuse", "`LGPL-2.1-only`", "linked into AppImage's runtime", "`notices/sources/libfuse/`"]
    refute rows.any? { |row| row.first(3) == [x86, "default", "libxcrypt"] }, "x86_64 Linux's default runtime contains no libxcrypt"
    %w[default copyleft].each do |runtime|
      assert_includes rows, [arm, runtime, "libxcrypt", "`LGPL-2.1-or-later`", "`lib/libcrypt.so.2`", "`notices/sources/libxcrypt/`"]
    end
    assert_equal ["Linux on x86-64 (x86_64-linux)", "Linux on ARM64 (aarch64-linux)"], rows.drop(1).map(&:first).uniq
  end

  def test_the_lgpl_section_no_longer_puts_every_libraries_source_in_one_folder
    lgpl = section(page.text, "Libraries under the LGPL")

    refute_includes lgpl, "into every app, in `notices/sources/libxcrypt/`"
    assert_includes lgpl, "the folder the table above gives for the runtime"
  end

  def test_a_platforms_section_says_which_runtime_contains_which_library
    text = page.text
    x86 = section(text, LicensingPage::TITLES.fetch("x86_64-linux"))

    assert_includes x86, "The default runtime contains libfuse (linked into AppImage's runtime); " \
      "the copyleft runtime contains libfuse (linked into AppImage's runtime) and libxcrypt (`lib/libcrypt.so.2`)."
    assert_includes x86, "`fledge-runtime-VERSION-x86_64-linux-copyleft-lgpl-sources.tar.gz`"
    assert_includes linux(text), "Both of its runtimes contain libfuse (linked into AppImage's runtime) and libxcrypt (`lib/libcrypt.so.2`)."
    assert_includes section(text, LicensingPage::TITLES.fetch("arm64-darwin")), "no LGPL library ships on this platform"
  end

  # The folder comes from the map, so a map that moves Outfit's source
  # moves the page's answer with it, and the page names no folder of its own.
  def test_the_page_takes_the_folder_of_outfits_source_from_the_map
    text = with_map { |map| map.fetch("outfit_lgpl").fetch("x86_64-linux").fetch("optin").first["source"] = "notices/elsewhere/libxcrypt/" }

    assert_includes lgpl_table(text), [
      LicensingPage::TITLES.fetch("x86_64-linux"),
      "copyleft",
      "libxcrypt",
      "`LGPL-2.1-or-later`",
      "`lib/libcrypt.so.2`",
      "`notices/outfit/elsewhere/libxcrypt/`",
]
  end

  # Outfit's notices list the components of Outfit's ruby, so a
  # platform whose ruby is Outfit's says the table lists Fledge's
  # additions alone.
  def test_a_platform_on_outfits_ruby_says_its_ruby_is_outfits
    text = page.text

    assert_includes section(text, LicensingPage::TITLES.fetch("x86_64-linux")), "The ruby in this platform's runtimes is [Outfit](https://github.com/outfit-rb)'s"
    refute_includes linux(text), "Outfit"
  end
end
