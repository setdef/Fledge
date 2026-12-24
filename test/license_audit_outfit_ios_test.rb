# frozen_string_literal: true

require "digest"
require "json"
require "yaml"
require_relative "test_helper"
require_relative "../tasks/runtime_builder"
require_relative "../tasks/license_audit"

# The license audit of an iOS runtime on Outfit's ruby: Outfit's XCFramework,
# whose two slices each hold the Ruby they run, listed in its SBOM by their
# paths from the runtime's top, and Fledge's own XCFramework beside it,
# which the audit judges against the real runtime/licenses.yml, with a
# runtime/sources.yml whose iOS Ruby pin lists the notices and SBOM of the
# tree.
class LicenseAuditOutfitIOSTest < Minitest::Test
  SLICES = %w[ios-arm64 ios-arm64-simulator].freeze
  ABI = "lib/ruby/4.1.0+8"
  LIBRUBY = "ruby 4.1.0dev (2026-12-12 master 8e92f5f0cb)\n"
  OPENSSL = "OpenSSL\n"
  FLEDGE_LIBRARY = "fledge_ruby_run_app\n"

  # Fledge's C, which the runtime holds as source.
  SOURCE_FILES = RuntimeBuilder::IOS::SOURCES.map { |path| File.basename(path) }.freeze

  NAMESPACE = "https://github.com/outfit-rb/builds/spdx/ruby-ios-test"

  def setup
    TestReaders.need(self, :macho)
    @tree = Dir.mktmpdir("license-audit-outfit-ios")
    @outfit = outfit_files
    @outfit.each { |path, bytes| write(path, bytes) }
    SLICES.each do |slice|
      write("OutfittedRuby.xcframework/#{slice}/#{ABI}/rubygems/defaults/operating_system.rb", "# Fledge's RubyGems defaults for a built app.\n")
      framework = "FledgeRuby.xcframework/#{slice}/FledgeRuby.framework"
      write("#{framework}/FledgeRuby", FLEDGE_LIBRARY)
      write("#{framework}/Info.plist", "<plist/>\n")
      write("#{framework}/Headers/fledge_ruby.h", "/* fledge */\n")
      write("#{framework}/Modules/module.modulemap", "framework module FledgeRuby {}\n")
    end
    SOURCE_FILES.each { |name| write("FledgeRuby/#{name}", "/* fledge */\n") }
    write("FledgeRuby.xcframework/Info.plist", "<plist/>\n")
    write("FledgeRuby.xcframework/fledge.xcframeworks/outfittedrubyext.openssl.bundle.plist", "<plist/>\n")
    write("notices/outfit/NOTICES.txt", "The ruby in this folder\n")
    write("notices/outfit/sbom.spdx.json", JSON.generate(outfit_sbom))
    @pins_dir = Dir.mktmpdir("license-audit-outfit-ios-pins")
    @sources = File.join(@pins_dir, "sources.yml")
    File.write(@sources, YAML.dump(sources))
  end

  def teardown
    FileUtils.rm_rf([@tree, @pins_dir])
  end

  # The audit takes each of Outfit's files in each slice as Outfit's by
  # its SHA-256 in the SBOM, at its path from the runtime's top, though
  # the runtime's two prefixes are the slices; it judges Fledge's
  # XCFramework and the RubyGems defaults it adds to each slice.
  def test_the_audit_judges_only_fledges_xcframework_and_the_defaults_and_leaves_outfits_to_outfits
    report = audit

    assert_empty report.violations.map(&:to_s)
    fledge = SLICES.flat_map do |slice|
      [
        "FledgeRuby.xcframework/#{slice}/FledgeRuby.framework/FledgeRuby",
        "FledgeRuby.xcframework/#{slice}/FledgeRuby.framework/Headers/fledge_ruby.h",
        "FledgeRuby.xcframework/#{slice}/FledgeRuby.framework/Info.plist",
        "FledgeRuby.xcframework/#{slice}/FledgeRuby.framework/Modules/module.modulemap",
        "OutfittedRuby.xcframework/#{slice}/#{ABI}/rubygems/defaults/operating_system.rb",
]
    end
    fledge += SOURCE_FILES.map { |name| "FledgeRuby/#{name}" }
    fledge += ["FledgeRuby.xcframework/Info.plist", "FledgeRuby.xcframework/fledge.xcframeworks/outfittedrubyext.openssl.bundle.plist"]
    assert_equal fledge.sort, report.owners.keys.sort
    assert_equal [*@outfit.keys, "notices/outfit/NOTICES.txt", "notices/outfit/sbom.spdx.json"].sort, report.vouched.keys.sort
  end

  def test_a_file_of_outfits_that_was_changed_is_fledges_to_account_for
    write("OutfittedRuby.xcframework/ios-arm64/#{ABI}/set.rb", "class Set; def changed; end; end\n")

    assert_includes audit.violations.map { |violation| [violation.rule, violation.path] }, ["unaccounted", "OutfittedRuby.xcframework/ios-arm64/#{ABI}/set.rb"]
  end

  def test_a_default_runtime_on_an_opt_in_ruby_is_refused
    bill = outfit_sbom
    gmp = { "SPDXID" => "SPDXRef-Package-gmp-ios", "name" => "GMP", "downloadLocation" => "NOASSERTION", "licenseConcluded" => "LGPL-3.0-or-later OR GPL-2.0-or-later" }
    write("notices/outfit/sbom.spdx.json", JSON.generate(bill.merge("name" => "ruby-ios_optin", "packages" => [gmp])))
    File.write(@sources, YAML.dump(sources))

    assert_equal [
      "comes from ruby-ios_optin, an opt-in ruby's, and this is a default runtime",
      "GMP is LGPL-3.0-or-later OR GPL-2.0-or-later, which Outfit rules opt-in only, and this is a default runtime",
    ],
      audit.violations.select { |violation| violation.rule == "outfit-default" }.map(&:message)
  end

  private def audit
    LicenseAudit.new(platform: "ios", tree: @tree, fledge: "0.0.0", sources: @sources).call
  end

  private def write(path, content)
    full = File.join(@tree, path)
    FileUtils.mkdir_p(File.dirname(full))
    File.binwrite(full, content)
  end

  # What Outfit's release holds that its SBOM lists, in each slice, by
  # path from the top of the ruby.
  private def outfit_files
    files = SLICES.flat_map do |slice|
      root = "OutfittedRuby.xcframework/#{slice}"
      {
        "#{root}/OutfittedRuby.framework/OutfittedRuby" => LIBRUBY,
        "#{root}/OutfittedRuby.framework/Info.plist" => "<plist/>\n",
        "#{root}/#{ABI}/arm64-darwin/openssl.bundle" => OPENSSL,
        "#{root}/#{ABI}/set.rb" => "class Set; end\n",
        "#{root}/libexec/cert.pem" => "-----BEGIN CERTIFICATE-----\n",
        "#{root}/outfit.links" => "outfittedrubyext.openssl.bundle\t#{ABI}/arm64-darwin/openssl.bundle\n",
      }.to_a
    end.to_h
    files.merge("OutfittedRuby.xcframework/Info.plist" => "<plist/>\n", "RUBY_DESCRIPTION" => "ruby 4.1.0dev (2026-12-12 master 8e92f5f0cb)\n")
  end

  # The SBOM Outfit's release writes for the ruby: every file, by its path
  # from the ruby's top, with its checksums.
  private def outfit_sbom
    files = @outfit.map do |path, bytes|
      checksums = [{ "algorithm" => "SHA256", "checksumValue" => Digest::SHA256.hexdigest(bytes) }]
      { "SPDXID" => "SPDXRef-File-#{path.tr('/+', '--')}", "fileName" => "./#{path}", "checksums" => checksums }
    end
    described = { "spdxElementId" => "SPDXRef-DOCUMENT", "relationshipType" => "DESCRIBES", "relatedSpdxElement" => "SPDXRef-Outfit-ruby" }
    { "spdxVersion" => "SPDX-2.3", "documentNamespace" => NAMESPACE, "files" => files, "relationships" => [described] }
  end

  # runtime/sources.yml, with an outfit pin for iOS that lists the tree's
  # notices and SBOM.
  private def sources
    YAML.safe_load_file(LicenseAudit::SOURCES).tap do |pins|
      sha = -> (path) { Digest::SHA256.file(File.join(@tree, path)).hexdigest }
      default = {
        "url" => "https://example.invalid/ruby.tar.gz",
        "sha256" => "0" * 64,
        "notices" => { "url" => "https://example.invalid/ruby.notices.txt", "sha256" => sha.call("notices/outfit/NOTICES.txt") },
        "sbom" => { "url" => "https://example.invalid/ruby.spdx.json", "sha256" => sha.call("notices/outfit/sbom.spdx.json") },
      }
      pins["outfit"]["platforms"]["ios"] = { "default" => default }
    end
  end
end
