# frozen_string_literal: true

require "digest"
require "json"
require "yaml"
require_relative "test_helper"
require_relative "support/binaries"
require_relative "../tasks/license_audit"

# The license audit of an Android runtime on Outfit's ruby: Outfit's AAR,
# whose libraries its SBOM lists as AAR!ENTRY, and the extensions that
# outfit.links names, which its SBOM lists where the app's Ruby has them;
# and Fledge's own AAR beside it, which the audit judges against the real
# runtime/licenses.yml, with a runtime/sources.yml whose android Ruby pin
# lists the notices and SBOM of the tree.
class LicenseAuditOutfitAndroidTest < Minitest::Test
  ABI = "lib/ruby/4.1.0+8"
  EXTENSION = "liboutfittedrubyext.4.1.0+8.x86_64-linux-android.openssl.so"
  LIBRUBY = Binaries.elf(needed: %w[libc.so], payload: "ruby 4.1.0dev (2026-12-12 master 8e92f5f0cb)").freeze

  # What Outfit's release holds that its SBOM lists: its AAR's entries,
  # and the files of the tree.
  OUTFIT = {
    "OutfittedRuby.aar!AndroidManifest.xml" => "<manifest/>\n",
    "OutfittedRuby.aar!jni/x86_64/libruby.so" => LIBRUBY,
    "#{ABI}/x86_64-linux-android/openssl.so" => Binaries.elf(needed: %w[libc.so], payload: "OpenSSL"),
    "#{ABI}/set.rb" => "class Set; end\n",
    "libexec/cert.pem" => "-----BEGIN CERTIFICATE-----\n",
    "outfit.links" => "x86_64\tlibruby.so\tlib/libruby.so\nx86_64\t#{EXTENSION}\t#{ABI}/x86_64-linux-android/openssl.so\n",
    "RUBY_DESCRIPTION" => "ruby 4.1.0dev (2026-12-12 master 8e92f5f0cb)\n",
  }.freeze

  FLEDGE_LIBRARY = Binaries.elf(needed: %w[liblog.so libz.so libdl.so libm.so libc.so], payload: "fledge_ruby_run_app").freeze
  FLEDGE_PROGRAM = Binaries.elf(needed: %w[libc.so], payload: "ruby").freeze

  GMP = Binaries.elf(needed: %w[libc.so], payload: "GMP 6.3.0").freeze
  GMP_BUILD = "how it was built\n"

  NAMESPACE = "https://github.com/outfit-rb/builds/spdx/ruby-android-test"

  def setup
    TestReaders.need(self, :elf)
    @tree = Dir.mktmpdir("license-audit-outfit-android")
    outfit_aar
    OUTFIT.reject { |path, _| path.include?("!") }.each { |path, bytes| write(path, bytes) }
    FileUtils.mkdir_p(File.join(@tree, "include"))
    write("include/fledge_ruby.h", "/* fledge */\n")
    write("#{ABI}/rubygems/defaults/operating_system.rb", "# Fledge's RubyGems defaults for a built app.\n")
    pack("FledgeRuby.aar", "AndroidManifest.xml" => "<manifest/>\n", "classes.jar" => "PK\x03\x04", "jni/x86_64/libfledgeruby.so" => FLEDGE_LIBRARY,
      "jni/x86_64/libfledgerubyexe.so" => FLEDGE_PROGRAM)
    write("notices/outfit/NOTICES.txt", "The ruby in this folder\n")
    write("notices/outfit/sbom.spdx.json", JSON.generate(outfit_sbom))
    @pins_dir = Dir.mktmpdir("license-audit-outfit-android-pins")
    @sources = File.join(@pins_dir, "sources.yml")
    File.write(@sources, YAML.dump(sources))
  end

  def teardown
    FileUtils.rm_rf([@tree, @pins_dir])
  end

  # The audit takes the entries of Outfit's AAR as Outfit's by their
  # SHA-256 in its SBOM, reading them inside the AAR, and the extension
  # outfit.links names as the file the app's Ruby has; it judges Fledge's
  # AAR, which holds the embedding API and the ruby program.
  def test_the_audit_judges_only_fledges_aar_and_leaves_outfits_to_outfits
    report = audit

    assert_empty report.violations.map(&:to_s)
    fledge = [
      "FledgeRuby.aar!AndroidManifest.xml",
      "FledgeRuby.aar!classes.jar",
      "FledgeRuby.aar!jni/x86_64/libfledgeruby.so",
      "FledgeRuby.aar!jni/x86_64/libfledgerubyexe.so",
      "include/fledge_ruby.h",
      "#{ABI}/rubygems/defaults/operating_system.rb",
    ]
    assert_equal fledge.sort, report.owners.keys.sort
    assert_equal [*OUTFIT.keys, "notices/outfit/NOTICES.txt", "notices/outfit/sbom.spdx.json"].sort, report.vouched.keys.sort
    assert_equal :system, report.links.fetch("FledgeRuby.aar!jni/x86_64/libfledgeruby.so").fetch("liblog.so")
  end

  def test_a_library_of_outfits_that_was_changed_is_fledges_to_account_for
    outfit_aar("jni/x86_64/libruby.so" => "#{LIBRUBY}changed")

    assert_includes audit.violations.map { |violation| [violation.rule, violation.path] }, ["unaccounted", "OutfittedRuby.aar!jni/x86_64/libruby.so"]
  end

  # Outfit's opt-in ruby keeps GMP inside its AAR, one library for each
  # ABI, where its SBOM names it, and GMP's source in the runtime.
  def test_the_audit_finds_an_opt_in_only_library_inside_outfits_aar
    opt_in("jni/x86_64/libgmp.so" => GMP)

    assert_empty audit(opt_in: true).violations.map(&:to_s)
  end

  # Gradle packs an AAR's native libraries into the APK's lib/, where the
  # licensing page says the app holds them.
  def test_the_licensing_page_gives_a_native_librarys_path_in_the_apk
    opt_in("jni/x86_64/libgmp.so" => GMP)
    held = audit(opt_in: true).outfit.opt_in_only_in_app

    assert_equal [["lib/x86_64/libgmp.so"]], held.map(&:files)
  end

  # A phone's default runtime is held to Outfit's rulings as a desktop's is.
  def test_the_audit_refuses_a_default_runtime_whose_aar_holds_an_opt_in_only_library
    opt_in("jni/x86_64/libgmp.so" => GMP)

    assert_includes audit.violations.map(&:to_s), "outfit-default: notices/outfit/sbom.spdx.json: GMP, which backs Integer arithmetic is " \
      "LGPL-3.0-or-later OR GPL-2.0-or-later, which Outfit rules opt-in only, and this is a default runtime"
  end

  def test_the_audit_refuses_an_aar_that_lacks_an_opt_in_only_library_the_sbom_gives
    opt_in({})

    assert_equal [["outfit-library", "OutfittedRuby.aar!jni/x86_64/libgmp.so"]], audit(opt_in: true).violations.map { |violation| [violation.rule, violation.path] }
  end

  private def audit(opt_in: false)
    LicenseAudit.new(platform: "android", tree: @tree, fledge: "0.0.0", sources: @sources, opt_in:).call
  end

  # Makes the tree an opt-in runtime's, whose SBOM lists GMP in Outfit's
  # AAR, and whose AAR holds +entries+ besides.
  private def opt_in(entries)
    outfit_aar(entries)
    write("notices/outfit/sources/gmp/BUILD.txt", GMP_BUILD)
    write("notices/outfit/sbom.spdx.json", JSON.generate(opt_in_sbom))
    File.write(@sources, YAML.dump(sources))
  end

  private def opt_in_sbom
    library = "OutfittedRuby.aar!jni/x86_64/libgmp.so"
    sbom = outfit_sbom(OUTFIT.merge(library => GMP, "notices/sources/gmp/BUILD.txt" => GMP_BUILD))
    common = { "downloadLocation" => "https://example.invalid/gmp.tar.xz", "licenseConcluded" => "LGPL-3.0-or-later OR GPL-2.0-or-later" }
    packages = [
      { "SPDXID" => "SPDXRef-Package-gmp-android", "name" => "GMP, which backs Integer arithmetic" }.merge(common),
      { "SPDXID" => "SPDXRef-Package-gmp-android-source", "name" => "GMP's source code", "comment" => "Ships as: notices/sources/gmp/, in every app" }.merge(common),
    ]
    link = { "spdxElementId" => file_id(library), "relationshipType" => "STATIC_LINK", "relatedSpdxElement" => "SPDXRef-Package-gmp-android" }
    sbom.merge("packages" => packages, "relationships" => [*sbom.fetch("relationships"), link])
  end

  private def write(path, content)
    full = File.join(@tree, path)
    FileUtils.mkdir_p(File.dirname(full))
    File.binwrite(full, content)
  end

  # Outfit's AAR, with +changed+ in place of what its SBOM lists.
  private def outfit_aar(changed = {})
    entries = OUTFIT.select { |path, _| path.start_with?("OutfittedRuby.aar!") }.transform_keys { |path| path.delete_prefix("OutfittedRuby.aar!") }
    pack("OutfittedRuby.aar", entries.merge("jni/x86_64/#{EXTENSION}" => OUTFIT.fetch("#{ABI}/x86_64-linux-android/openssl.so")).merge(changed))
  end

  # The zip +name+ in the tree, holding +entries+.
  private def pack(name, entries)
    Dir.mktmpdir("aar") do |folder|
      entries.each do |path, bytes|
        FileUtils.mkdir_p(File.dirname(File.join(folder, path)))
        File.binwrite(File.join(folder, path), bytes)
      end
      FileUtils.rm_f(File.join(@tree, name))
      system("zip", "-q", "-r", File.join(@tree, name), ".", chdir: folder, exception: true)
    end
  end

  # The SBOM Outfit's release writes for the ruby: every file, by its path
  # in the ruby's folder, with its checksums, an entry of the AAR as
  # AAR!ENTRY.
  private def outfit_sbom(listed = OUTFIT)
    files = listed.map do |path, bytes|
      checksums = [{ "algorithm" => "SHA256", "checksumValue" => Digest::SHA256.hexdigest(bytes) }]
      { "SPDXID" => file_id(path), "fileName" => "./#{path}", "checksums" => checksums }
    end
    described = { "spdxElementId" => "SPDXRef-DOCUMENT", "relationshipType" => "DESCRIBES", "relatedSpdxElement" => "SPDXRef-Outfit-ruby" }
    { "spdxVersion" => "SPDX-2.3", "documentNamespace" => NAMESPACE, "files" => files, "relationships" => [described] }
  end

  private def file_id(path) = "SPDXRef-File-#{path.tr('/+!', '---')}"

  # runtime/sources.yml, with an outfit pin for android that lists the
  # tree's notices and SBOM as each runtime's.
  private def sources
    YAML.safe_load_file(LicenseAudit::SOURCES).tap do |pins|
      pins["outfit"]["platforms"]["android"] = %w[default optin].to_h { |runtime| [runtime, outfit_pin] }
    end
  end

  private def outfit_pin
    sha = -> (path) { Digest::SHA256.file(File.join(@tree, path)).hexdigest }
    {
      "url" => "https://example.invalid/ruby.tar.gz",
      "sha256" => "0" * 64,
      "notices" => { "url" => "https://example.invalid/ruby.notices.txt", "sha256" => sha.call("notices/outfit/NOTICES.txt") },
      "sbom" => { "url" => "https://example.invalid/ruby.spdx.json", "sha256" => sha.call("notices/outfit/sbom.spdx.json") },
    }
  end
end
