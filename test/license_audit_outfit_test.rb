# frozen_string_literal: true

require "digest"
require "json"
require "yaml"
require_relative "test_helper"
require_relative "support/binaries"
require_relative "../tasks/license_audit"
require_relative "../tasks/licensing_page"

# The license audit of a runtime whose ruby is Outfit's
# (LicenseAudit::OutfitRuby): a small tree shaped like an x86_64 Linux
# runtime made from one, Outfit's files listed in an SBOM written as
# Outfit's release writes it, and the files Fledge adds, audited against
# the real runtime/licenses.yml and a runtime/sources.yml with a pin of
# Outfit's for its notices and SBOM.
class LicenseAuditOutfitTest < Minitest::Test
  OUTFIT = {
    "lib/libruby.so.4.1.0" => Binaries.elf(needed: %w[libcrypt.so.2 libc.so.6], payload: "ruby 4.1.0dev"),
    "lib/libcrypt.so.2" => Binaries.elf(needed: %w[libc.so.6], payload: "XCRYPT_4.4\0yescrypt-ROMhash"),
    "lib/ruby/4.1.0+8/set.rb" => "class Set; end\n",
    "lib/ruby/4.1.0+8/x86_64-linux/openssl.so" => Binaries.elf(needed: %w[libc.so.6], payload: "OpenSSL"),
    "lib/ruby/gems/4.1.0+8/specifications/default/json-3.2.0.gemspec" => "Gem::Specification.new { |s| s.name = 'json'; s.version = '3.2.0'; s.licenses = ['GPL-2.0'] }\n",
    "libexec/cert.pem" => "-----BEGIN CERTIFICATE-----\n",
    "RUBY_DESCRIPTION" => "ruby 4.1.0dev (2026-12-12 master 8e92f5f0cb)\n",
  }.freeze

  # A file of the source of libxcrypt, which Outfit's ruby carries in
  # notices/sources/ and a runtime keeps in notices/outfit/sources/.
  LIBRARY_SOURCE = "notices/sources/libxcrypt/BUILD.txt"

  NAMESPACE = "https://github.com/outfit-rb/builds/spdx/ruby-x86_64_linux-test"

  # Where Outfit's SBOM says each library and its source were downloaded.
  LIBXCRYPT = "https://example.invalid/libxcrypt-4.5.2.tar.xz"

  RUBY = { "SPDXID" => "SPDXRef-Outfit-ruby", "name" => "ruby", "downloadLocation" => "NOASSERTION", "licenseConcluded" => "Ruby" }.freeze

  def setup
    @tree = Dir.mktmpdir("license-audit-outfit")
    OUTFIT.each { |path, bytes| write(path, bytes) }
    FileUtils.ln_s("libruby.so.4.1.0", File.join(@tree, "lib/libruby.so.4.1"))
    write(LicenseAudit::OutfitRuby.app_path(LIBRARY_SOURCE), "how it was built\n")
    write("notices/outfit/NOTICES.txt", "The ruby in this folder\n")
    write("notices/outfit/sbom.spdx.json", JSON.generate(outfit_sbom))
    write("launcher", Binaries.elf(needed: %w[libc.so.6], payload: "GCC: (GNU) 14.2.1"))
    write("bin/ruby", Binaries.elf(needed: %w[libcrypt.so.2 libc.so.6], payload: "ruby: could not run GCC: (GNU) 14.2.1"))
    write("lib/ruby/4.1.0+8/rubygems/defaults/operating_system.rb", "# Fledge's RubyGems defaults for a built app.\n")
    @pins_dir = Dir.mktmpdir("license-audit-outfit-pins")
    @sources = File.join(@pins_dir, "sources.yml")
    File.write(@sources, YAML.dump(sources))
  end

  def teardown
    FileUtils.rm_rf([@tree, @pins_dir])
  end

  def test_the_audit_judges_only_the_files_fledge_adds_to_outfits_ruby
    report = audit

    assert_empty report.violations.map(&:to_s)
    assert_equal %w[bin/ruby launcher lib/ruby/4.1.0+8/rubygems/defaults/operating_system.rb], report.owners.keys.sort
    assert_equal [*OUTFIT.keys, "lib/libruby.so.4.1", "notices/outfit/NOTICES.txt", "notices/outfit/sbom.spdx.json", "notices/outfit/sources/libxcrypt/BUILD.txt"].sort,
      report.vouched.keys.sort
    assert_equal %w[fledge gcc-runtime ruby-main], report.present.map(&:id).sort
  end

  def test_a_file_of_outfits_that_was_changed_is_fledges_to_account_for
    write("lib/ruby/4.1.0+8/set.rb", "class Set; def changed; end; end\n")

    assert_includes audit.violations.map { |violation| [violation.rule, violation.path] }, ["unaccounted", "lib/ruby/4.1.0+8/set.rb"]
  end

  def test_an_sbom_that_is_not_the_one_outfits_release_lists_vouches_for_nothing
    sources.dig("outfit", "platforms", "x86_64-linux", "default", "sbom")["sha256"] = "0" * 64
    File.write(@sources, YAML.dump(sources))

    rules = audit.violations.map { |violation| [violation.rule, violation.path] }

    assert_includes rules, ["outfit", "notices/outfit/sbom.spdx.json"]
    assert_includes rules, ["unaccounted", "lib/libruby.so.4.1.0"]
  end

  def test_the_sbom_refers_to_outfits_for_the_ruby_and_the_libraries_fledges_files_load
    report = audit
    sbom = LicenseAudit::Spdx.new(report, commit: "5d14416a", created: Time.utc(2026, 12, 12)).to_h
    relationships = sbom.fetch("relationships").map { |relationship| relationship.values_at("spdxElementId", "relationshipType", "relatedSpdxElement") }
    ruby = sbom.fetch("files").find { |file| file.fetch("fileName") == "./bin/ruby" }.fetch("SPDXID")

    assert_equal [
{
"externalDocumentId" => "DocumentRef-outfit-ruby",
"spdxDocument" => NAMESPACE,
"checksum" => { "algorithm" => "SHA1", "checksumValue" => Digest::SHA1.file(File.join(@tree, "notices/outfit/sbom.spdx.json")).hexdigest },
},
],
      sbom.fetch("externalDocumentRefs")
    assert_equal %w[./bin/ruby ./launcher ./lib/ruby/4.1.0+8/rubygems/defaults/operating_system.rb], sbom.fetch("files").map { |file| file.fetch("fileName") }
    assert_includes relationships, ["SPDXRef-Package-runtime", "CONTAINS", "DocumentRef-outfit-ruby:SPDXRef-Outfit-ruby"]
    assert_includes relationships, [ruby, "DYNAMIC_LINK", "DocumentRef-outfit-ruby:SPDXRef-File-lib-libcrypt.so.2"]
    assert_equal({ "SPDXRef-File-lib-libcrypt.so.2" => "lib/libcrypt.so.2" }, report.loads)
    assert_equal "-#{sources.dig('outfit', 'platforms', 'x86_64-linux', 'default', 'sha256')[0, 16]}", sbom.fetch("documentNamespace")[-17..]
  end

  def test_the_notices_send_the_reader_to_outfits_for_the_ruby
    run = LicenseAudit.new(platform: "x86_64-linux", tree: @tree, fledge: "0.0.0", sources: @sources)
    text = LicenseAudit::Notices.new(run.call, commit: "5d14416a", map: run.map).text
    head = text.split("COMPONENTS").first.tr("\n", " ")

    assert_includes head, "The ruby in this runtime is Outfit's (https://github.com/outfit-rb), which gives its own notices: " \
      "notices/outfit/NOTICES.txt, with its SBOM in notices/outfit/sbom.spdx.json"
    assert_includes head, "https://example.invalid/ruby.notices.txt"
    assert_includes head, "notices/sbom.spdx.json, an SPDX 2.3 software bill of materials, lists every file Fledge added to the runtime"
    refute_includes text, "json (default gem)"
  end

  # A default runtime takes Outfit's default ruby, which holds only what
  # Outfit rules "both", so the audit fails one whose ruby lists anything
  # else: every app gets what the runtime holds, whatever its project chose.
  def test_a_default_runtime_whose_ruby_holds_an_opt_in_only_component_is_refused
    write("notices/outfit/sbom.spdx.json", JSON.generate(opt_in_sbom))
    repin

    assert_includes default_problems, "libxcrypt, which backs String#crypt is LGPL-2.1-or-later, which Outfit rules opt-in only, and this is a default runtime"
  end

  # A part under such a license counts beside one Outfit has no ruling on,
  # and so does the one it has no ruling on.
  def test_a_default_runtime_whose_ruby_holds_a_component_outfit_does_not_rule_both_is_refused
    ["CC-BY-2.5 AND LicenseRef-unknown", "LicenseRef-unknown"].each do |license|
      write("notices/outfit/sbom.spdx.json", JSON.generate(outfit_sbom([package("icons", "icons", license, "Ships as: icons.png")])))
      repin

      assert_equal ["icons is #{license}, which Outfit has no ruling on, and this is a default runtime"], default_problems
    end
  end

  # An opt-in ruby may hold nothing opt-in only, as macOS's once did, and
  # is still never a default runtime's: its archive's name, or its SBOM's,
  # says which it is.
  def test_a_default_runtime_whose_ruby_came_from_an_opt_in_archive_is_refused
    sources.dig("outfit", "platforms", "x86_64-linux", "default")["url"] = "https://example.invalid/ruby-4.1.0.x86_64_linux_optin.tar.gz"
    File.write(@sources, YAML.dump(sources))

    assert_equal ["comes from ruby-4.1.0.x86_64_linux_optin.tar.gz, an opt-in ruby's, and this is a default runtime"], default_problems

    write("notices/outfit/sbom.spdx.json", JSON.generate(outfit_sbom.merge("name" => "ruby-x86_64_linux_optin")))
    repin

    assert_equal ["comes from ruby-x86_64_linux_optin, an opt-in ruby's, and this is a default runtime"], default_problems
  end

  def test_an_opt_in_runtime_may_hold_an_opt_in_archives_ruby
    opt_in_pin
    sources.dig("outfit", "platforms", "x86_64-linux", "optin")["url"] = "https://example.invalid/ruby-4.1.0.x86_64_linux_optin.tar.gz"
    File.write(@sources, YAML.dump(sources))

    assert_empty audit(opt_in: true).violations.map(&:to_s)
  end

  # The licensing page's section for a platform on Outfit's ruby, written
  # from the audit of such a runtime: its table lists only what Fledge
  # adds, and libxcrypt, which is Outfit's to list, is in the table of
  # neither runtime, and the section says only the opt-in runtime
  # contains it.
  def test_the_licensing_page_lists_only_what_fledge_adds_to_outfits_ruby
    run = LicenseAudit.new(platform: "x86_64-linux", tree: @tree, fledge: "0.0.0", sources: @sources)
    report = run.call
    opt_in_pin
    found = LicensingPage::Findings.of("x86_64-linux", run, report, LicenseAudit::OutfitRuby.new(@tree, outfit_pin).opt_in_only)
    text = LicensingPage.new(LicensingPage.load.merge("x86_64-linux" => found), version: "9.8.7").text
    title = Regexp.escape(LicensingPage::TITLES.fetch("x86_64-linux"))
    section = text[/^## #{title}\n.*?(?=^## )/m].to_s

    rows = [
      "Fledge launcher and RubyGems defaults",
      "GCC's runtime library (libgcc), linked statically into the launcher and bin/ruby (-static-libgcc)",
      "Ruby's main.c, adapted in the launcher and the runtime's ruby",
    ]
    assert_equal rows, section.scan(/^\| ([^|]+?) \| \S/).flatten - ["Component"]
    assert_includes section, "is [Outfit](https://github.com/outfit-rb)'s"
    assert_includes section, "**Only on the opt-in runtime:** libfuse (linked into AppImage's runtime) and libxcrypt (`lib/libcrypt.so.2`)."
  end

  # The opt-in runtime holds Outfit's opt-in ruby, whose notices and SBOM
  # the pin lists apart from the default ruby's, so the command is told
  # which runtime a tree is.
  def test_the_command_judges_a_opt_in_runtime_by_the_opt_in_ruby
    opt_in_pin
    sources.dig("outfit", "platforms", "x86_64-linux").delete("default")
    File.write(@sources, YAML.dump(sources))
    out = StringIO.new
    arguments = %w[--platform x86_64-linux --version 0.0.0 --opt-in --tree] << @tree

    assert_equal 0, LicenseAudit::CLI.new(arguments, out:, pins: @sources).call, out.string
  end

  # The folder the licensing page gives for the source of one of Outfit's
  # libraries is where the runtime keeps a file Outfit's SBOM lists there:
  # the audit takes the file at that path as Outfit's.
  def test_outfits_files_are_in_the_runtime_where_the_page_says_their_source_is
    kept = LicenseAudit::OutfitRuby.app_path(LIBRARY_SOURCE)

    assert_equal "notices/outfit/sources/libxcrypt/BUILD.txt", kept
    refute_nil LicenseAudit::OutfitRuby.new(@tree, outfit_pin).vouched([kept]).fetch(kept)
  end

  # A Windows runtime keeps its ruby in ruby/, so the audit takes a file
  # there as Outfit's by its path in Outfit's ruby, and not a file that is
  # at that path in the runtime itself. The ruby's description is at the
  # runtime's top, where fledge build reads it.
  def test_a_windows_runtimes_files_are_outfits_by_their_path_in_its_ruby_folder
    tree = File.join(@tree, "windows")
    text = { "lib/ruby/4.1.0+8/set.rb" => "class Set; end\n", "RUBY_DESCRIPTION" => "ruby 4.1.0dev (2026-12-12 master 8e92f5f0cb)\r\n" }
    written = ["ruby/lib/ruby/4.1.0+8/set.rb", "lib/ruby/4.1.0+8/set.rb", "RUBY_DESCRIPTION", "ruby/RUBY_DESCRIPTION"]
    written.each { |path| write("windows/#{path}", text.fetch(path.delete_prefix("ruby/"))) }
    %w[NOTICES.txt sbom.spdx.json].each { |name| write("windows/notices/outfit/#{name}", File.binread(File.join(@tree, "notices/outfit", name))) }
    listed = text.map { |path, bytes| { "SPDXID" => "SPDXRef-File-#{path.tr('/+_', '---')}", "fileName" => "./#{path}", "checksums" => [{ "algorithm" => "SHA256", "checksumValue" => Digest::SHA256.hexdigest(bytes) }] } }
    write("windows/notices/outfit/sbom.spdx.json", JSON.generate(opt_in_sbom.merge("files" => listed)))
    pin = outfit_pin(tree)

    assert_equal ["RUBY_DESCRIPTION", "ruby/lib/ruby/4.1.0+8/set.rb"], LicenseAudit::OutfitRuby.new(tree, pin, folder: "ruby/").vouched(written).keys.sort
    opt_in_pin
    library = LicenseAudit::OutfitRuby.new(@tree, outfit_pin, folder: "ruby/").opt_in_only.first

    assert_equal %w[ruby/lib/libcrypt.so.2], library.files
    assert_equal "notices/outfit/sources/libxcrypt/", library.source
  end

  # The licensing page tells a developer which libraries an opt-in runtime
  # contains and where its app holds their source, from what Outfit's SBOM
  # says of the components it rules "opt-in only", so the audit of that
  # runtime fails when its tree lacks one.
  def test_the_audit_of_an_opt_in_runtime_fails_when_it_lacks_a_file_or_the_folder_of_source_the_sbom_gives
    opt_in_pin
    FileUtils.rm(File.join(@tree, "lib/libcrypt.so.2"))
    FileUtils.rm_rf(File.join(@tree, "notices/outfit/sources"))

    assert_equal %w[lib/libcrypt.so.2 notices/outfit/sources/libxcrypt/], library_problems.map(&:path)
  end

  def test_a_component_under_the_lgpl_with_no_source_in_the_sbom_is_refused
    rewrite_sbom { |bill| bill["packages"].reject! { |package| package["SPDXID"].end_with?("-source") } }

    assert_equal ["lists no source of libxcrypt, which is under LGPL-2.1-or-later"], library_problems.map(&:message)
  end

  # A developer may take any license a component offers, so its source is
  # there when one of them asks for it.
  def test_a_component_with_a_choice_of_licenses_needs_its_source_when_any_asks_for_it
    ["LGPL-3.0-or-later OR GPL-2.0-or-later", "MPL-2.0 OR GPL-2.0-or-later"].each do |license|
      rewrite_sbom do |bill|
        bill["packages"].reject! { |package| package["SPDXID"].end_with?("-source") }
        bill["packages"][1]["licenseConcluded"] = license
      end

      assert_equal ["lists no source of libxcrypt, which is under #{license}"], library_problems.map(&:message)
    end
  end

  def test_an_opt_in_only_component_whose_license_asks_for_no_source_needs_none
    rewrite_sbom do |bill|
      bill["packages"].reject! { |package| package["SPDXID"].end_with?("-source") }
      bill["packages"][1]["licenseConcluded"] = "CC-BY-2.5"
    end

    assert_empty library_problems
  end

  def test_a_component_the_maps_outfit_lgpl_names_and_the_sbom_lacks_is_refused
    opt_in_pin
    map = YAML.safe_load_file(LicenseAudit::MAP)
    map["outfit_lgpl"] = { "x86_64-linux" => { "optin" => { "glibc-start-aarch64" => { "held_in" => ["launcher"] } } } }
    path = File.join(@pins_dir, "licenses.yml")
    File.write(path, YAML.dump(map))

    assert_equal ["lists no opt-in only component glibc-start-aarch64, which runtime/licenses.yml's outfit_lgpl names"],
      library_problems(map: path).map(&:message)
  end

  private def audit(opt_in: false)
    LicenseAudit.new(platform: "x86_64-linux", tree: @tree, fledge: "0.0.0", sources: @sources, opt_in:).call
  end

  # What keeps the tree's ruby, as the pin lists it, from being a default
  # runtime's.
  private def default_problems
    audit.violations.select { |violation| violation.rule == "outfit-default" }.map(&:message)
  end

  # Makes the tree's ruby an opt-in one, whose SBOM lists libxcrypt.
  private def opt_in_pin
    rewrite_sbom
  end

  # Gives the tree the opt-in ruby's SBOM, as the block changes it.
  private def rewrite_sbom
    bill = opt_in_sbom
    yield bill if block_given?
    write("notices/outfit/sbom.spdx.json", JSON.generate(bill))
    repin
  end

  # Has the outfit pin list the tree's SBOM, for either runtime.
  private def repin
    sources["outfit"]["platforms"]["x86_64-linux"] = %w[default optin].to_h { |runtime| [runtime, outfit_pin] }
    File.write(@sources, YAML.dump(sources))
  end

  private def library_problems(map: LicenseAudit::MAP)
    report = LicenseAudit.new(platform: "x86_64-linux", tree: @tree, map:, fledge: "0.0.0", sources: @sources, opt_in: true).call
    report.violations.select { |violation| violation.rule == "outfit-library" }
  end

  private def write(path, content)
    full = File.join(@tree, path)
    FileUtils.mkdir_p(File.dirname(full))
    File.binwrite(full, content)
  end

  # The SBOM Outfit's release writes for the ruby: every file, by its path
  # in the ruby's folder, with its checksums, and the ruby's +packages+.
  private def outfit_sbom(packages = [])
    files = OUTFIT.map do |path, bytes|
      checksums = [
        { "algorithm" => "SHA1", "checksumValue" => Digest::SHA1.hexdigest(bytes) },
        { "algorithm" => "SHA256", "checksumValue" => Digest::SHA256.hexdigest(bytes) },
      ]
      { "SPDXID" => "SPDXRef-File-#{path.tr('/+', '--')}", "fileName" => "./#{path}", "checksums" => checksums }
    end
    files << {
"SPDXID" => "SPDXRef-File-library-source",
"fileName" => "./#{LIBRARY_SOURCE}",
"checksums" => [{ "algorithm" => "SHA256", "checksumValue" => Digest::SHA256.hexdigest("how it was built\n") }],
}
    { "spdxVersion" => "SPDX-2.3", "documentNamespace" => NAMESPACE, "packages" => [RUBY, *packages], "files" => files, "relationships" => outfit_relationships }
  end

  # The SBOM of an opt-in ruby, which holds libxcrypt.
  private def opt_in_sbom = outfit_sbom(outfit_packages)

  private def outfit_packages
    [
      package("libxcrypt", "libxcrypt, which backs String#crypt", "LGPL-2.1-or-later", "Ships as: lib/libcrypt.so.2"),
      package("libxcrypt-source", "libxcrypt's source code", "LGPL-2.1-or-later", "Ships as: notices/sources/libxcrypt/, in every app"),
    ]
  end

  private def package(id, name, license, comment)
    { "SPDXID" => "SPDXRef-Package-#{id}", "name" => name, "downloadLocation" => LIBXCRYPT, "licenseConcluded" => license, "comment" => comment }
  end

  private def outfit_relationships
    library = "SPDXRef-File-lib-libcrypt.so.2"
    [
      ["SPDXRef-DOCUMENT", "DESCRIBES", "SPDXRef-Outfit-ruby"],
      ["SPDXRef-Package-libxcrypt", "CONTAINS", library],
      [library, "STATIC_LINK", "SPDXRef-Package-libxcrypt"],
    ].map { |from, type, to| { "spdxElementId" => from, "relationshipType" => type, "relatedSpdxElement" => to } }
  end

  # runtime/sources.yml, with an outfit pin for the tree's notices and
  # SBOM.
  private def sources
    @sources_yml ||= YAML.safe_load_file(LicenseAudit::SOURCES).tap do |pins|
      pins["outfit"] = { "platforms" => { "x86_64-linux" => { "default" => outfit_pin } } }
    end
  end

  private def outfit_pin(tree = @tree)
    sha = -> (path) { Digest::SHA256.file(File.join(tree, path)).hexdigest }
    {
      "url" => "https://example.invalid/ruby.tar.gz",
      "sha256" => "0" * 64,
      "notices" => { "url" => "https://example.invalid/ruby.notices.txt", "sha256" => sha.call("notices/outfit/NOTICES.txt") },
      "sbom" => { "url" => "https://example.invalid/ruby.spdx.json", "sha256" => sha.call("notices/outfit/sbom.spdx.json") },
    }
  end
end
