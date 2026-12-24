# frozen_string_literal: true

require_relative "test_helper"
require "json"
require "yaml"

# Fledge::Sbom: what fledge build reads of the software bill of materials
# a runtime and an app hold. test/license_audit_test.rb reads the one the
# license audit writes.
class SbomTest < Minitest::Test
  def rows(packages)
    packages.map { |id, name, license| { "SPDXID" => "SPDXRef-Package-#{id}", "name" => name, "licenseConcluded" => license } }
  end

  def sbom(*packages)
    Fledge::Sbom.new(JSON.generate("packages" => rows(packages)), "the runtime")
  end

  # The licenses Outfit rules "opt-in only" count, the MPL-2.0 and CPL-1.0
  # with the LGPL; one it rules "both", an exception's, a license it has
  # no ruling on, the runtime itself, and a published source don't.
  def test_names_each_opt_in_component_with_its_license
    held = sbom(
      ["runtime", "fledge-runtime-x86_64-linux-optin", "NOASSERTION"],
      ["zlib", "zlib, compiled into Ruby's zlib extension", "Zlib"],
      ["gcc-runtime", "GCC's runtime library (libgcc)", "GPL-3.0-or-later WITH GCC-exception-3.1"],
      ["ca-certificates", "Mozilla's CA certificates, as curl publishes them", "MPL-2.0"],
      ["libxcrypt", "libxcrypt, which backs String#crypt, as Alpine builds it", "LGPL-2.1-or-later"],
      ["nsis", "NSIS, whose makensis makes an app's setup program", "Zlib AND bzip2-1.0.6 AND CPL-1.0"],
      ["libxcrypt-source", "libxcrypt's source code, as its authors released it", "LGPL-2.1-or-later"],
      ["unruled", "something under a license Outfit has not ruled on", "GPL-2.0-only"],
    ).opt_in_only

    assert_equal ["Mozilla's CA certificates (MPL-2.0)", "libxcrypt (LGPL-2.1-or-later)", "NSIS (Zlib AND bzip2-1.0.6 AND CPL-1.0)"],
      held.map(&:to_s)
  end

  # A default runtime holds NSIS for fledge build to run, and no app built
  # on it contains NSIS (runtime/licenses.yml's tool_only), so its bill
  # says so and the app's opt-in components don't name it.
  def test_leaves_out_a_tool_that_only_makes_an_app
    nsis = {
"SPDXID" => "SPDXRef-Package-nsis",
"name" => "NSIS, whose makensis makes",
"licenseConcluded" => "Zlib AND bzip2-1.0.6 AND CPL-1.0",
"comment" => "Ships as: tools/nsis/. It is #{Fledge::Sbom::TOOL_ONLY}, which no app built on this runtime contains",
}
    other = rows([["libxcrypt", "libxcrypt, which backs String#crypt", "LGPL-2.1-or-later"]])

    held = Fledge::Sbom.new(JSON.generate("packages" => [nsis, *other]), "the runtime").opt_in_only

    assert_equal ["libxcrypt (LGPL-2.1-or-later)"], held.map(&:to_s)
  end

  # A bill reads the same from an app's folder as from a runtime's archive.
  def test_reads_the_bill_in_a_folder
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "notices", "outfit"))
      File.write(File.join(dir, "notices", "sbom.spdx.json"), FakeRuntime.sbom_beside_outfits("Fledge" => "MIT").content)
      File.write(File.join(dir, "notices", "outfit", "sbom.spdx.json"), FakeRuntime.outfit_sbom("GMP, which backs" => "LGPL-3.0-or-later").content)

      assert_equal ["GMP (LGPL-3.0-or-later)"], Fledge::Sbom.in(dir).not_for_every_app.map(&:to_s)
    end
  end

  # A runtime on a ruby Outfit built keeps Outfit's bill of materials
  # for that ruby, which its own refers to, so the copyleft components
  # of both are what the app gets.
  def test_names_the_opt_in_components_of_the_bill_it_refers_to_after_its_own
    own = { "externalDocumentRefs" => [{ "externalDocumentId" => "DocumentRef-outfit-ruby" }], "packages" => rows([["libfuse", "libfuse, which mounts", "LGPL-2.1-only"]]) }
    outfit = rows([
      ["ruby", "ruby-x86_64_linux_optin", "NOASSERTION"],
      ["libxcrypt", "libxcrypt, which backs String#crypt, as Alpine builds it", "LGPL-2.1-or-later"],
      ["libxcrypt-source", "libxcrypt's source code", "LGPL-2.1-or-later"],
    ])

    held = Fledge::Sbom.new(JSON.generate(own), "the runtime", referred: JSON.generate("packages" => outfit)).opt_in_only

    assert_equal ["libfuse (LGPL-2.1-only)", "libxcrypt (LGPL-2.1-or-later)"], held.map(&:to_s)
  end

  def test_a_bill_that_refers_to_a_bill_the_runtime_lacks_or_has_damaged_is_refused
    own = JSON.generate("externalDocumentRefs" => [{ "externalDocumentId" => "DocumentRef-outfit-ruby" }], "packages" => [])

    missing = assert_raises(Fledge::Error) { Fledge::Sbom.new(own, "dist/Player") }
    damaged = assert_raises(Fledge::Error) { Fledge::Sbom.new(own, "dist/Player", referred: "not JSON") }

    assert_equal "dist/Player has no notices/outfit/sbom.spdx.json, the bill of materials of its ruby, which its notices/sbom.spdx.json refers to",
      missing.message
    assert_equal "dist/Player's notices/outfit/sbom.spdx.json is damaged: it is not the software bill of materials Outfit wrote", damaged.message
  end

  def test_a_file_that_is_not_the_bill_of_materials_is_refused
    ["", "not JSON", "{}", "[]", '{"packages": 1}'].each do |text|
      error = assert_raises(Fledge::Error, text) { Fledge::Sbom.new(text, "dist/Player") }
      assert_equal "dist/Player's notices/sbom.spdx.json is damaged: it is not the software bill of materials Fledge wrote", error.message
    end
  end

  # The bill's own package is the runtime, which no license ruling is
  # about, though what it contains is judged.
  def test_judges_what_the_described_runtime_contains_and_not_the_runtime
    packages = rows([["runtime", "fledge-runtime-x86_64-linux", "NOASSERTION"], ["libfuse", "libfuse, which mounts", "LGPL-2.1-only"]])
    relationships = [
      { "spdxElementId" => "SPDXRef-DOCUMENT", "relationshipType" => "DESCRIBES", "relatedSpdxElement" => "SPDXRef-Package-runtime" },
      { "spdxElementId" => "SPDXRef-Package-runtime", "relationshipType" => "CONTAINS", "relatedSpdxElement" => "SPDXRef-Package-libfuse" },
    ]

    held = Fledge::Sbom.new(JSON.generate("packages" => packages, "relationships" => relationships), "the runtime").not_for_every_app

    assert_equal ["libfuse (LGPL-2.1-only)"], held.map(&:to_s)
  end

  # A tool's files are those it contains: not a package it contains, which
  # has no bytes of its own, nor a file it only depends on, nor another
  # package's file. A file may list checksums besides its SHA-256.
  def test_gives_the_sha256_of_each_file_that_a_tool_that_only_makes_an_app_contains
    packages = rows([["nsis", "NSIS", "CPL-1.0"], ["other", "another component", "MIT"]])
    packages.first["comment"] = "It is #{Fledge::Sbom::TOOL_ONLY}"
    files = %w[1 2 3].map do |number|
      sums = [{ "algorithm" => "SHA1", "checksumValue" => "sha1 of #{number}" }, { "algorithm" => "SHA256", "checksumValue" => "sha256 of #{number}" }]
      { "SPDXID" => "SPDXRef-File-#{number}", "checksums" => sums }
    end
    held = [%w[nsis CONTAINS File-1], %w[nsis CONTAINS Package-plugin], %w[nsis DEPENDS_ON File-2], %w[other CONTAINS File-3]]
    relationships = held.map do |tool, type, to|
      { "spdxElementId" => "SPDXRef-Package-#{tool}", "relationshipType" => type, "relatedSpdxElement" => "SPDXRef-#{to}" }
    end

    bill = Fledge::Sbom.new(JSON.generate("packages" => packages, "files" => files, "relationships" => relationships), "the runtime")

    assert_equal ["sha256 of 1"], bill.tool_files
  end

  # One opt-in bill of the two makes the runtime opt-in, and only the end
  # of a bill's name says so.
  def test_a_runtime_is_opt_in_when_the_name_of_either_of_its_bills_ends_as_an_opt_in_ones
    own = -> (name) { JSON.generate("name" => name, "externalDocumentRefs" => [{ "externalDocumentId" => "DocumentRef-outfit-ruby" }], "packages" => []) }
    outfit = -> (name) { JSON.generate("name" => name, "packages" => []) }
    opt_in = -> (first, second) { Fledge::Sbom.new(own.call(first), "the runtime", referred: outfit.call(second)).opt_in? }

    assert opt_in.call("fledge-runtime-x86_64-linux", "ruby-x86_64_linux_optin")
    refute opt_in.call("fledge-runtime-x86_64-linux_optin_tools", "ruby-x86_64_linux")
  end

  # A bill is UTF-8, whatever encoding the developer's locale gives Ruby.
  def test_reads_the_bill_in_a_folder_as_utf_8_in_any_locale
    default = Encoding.default_external
    verbose, $VERBOSE = $VERBOSE, nil
    Encoding.default_external = Encoding::US_ASCII
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "notices"))
      File.binwrite(File.join(dir, "notices", "sbom.spdx.json"), FakeRuntime.sbom("Jos\u00e9's library" => "MPL-2.0").content)

      assert_equal ["Jos\u00e9's library (MPL-2.0)"], Fledge::Sbom.in(dir).opt_in_only.map(&:to_s)
    end
  ensure
    Encoding.default_external = default
    $VERBOSE = verbose
  end

  # Fledge::Sbom tells a component's published source by its identifier.
  def test_the_license_map_marks_each_published_source_in_its_identifier
    components = YAML.safe_load_file(File.expand_path("../runtime/licenses.yml", __dir__)).fetch("components")
    sources = components.select { |entry| entry.fetch("kind") == "source" }

    refute_empty sources
    assert_equal sources, components.select { |entry| entry.fetch("id").end_with?(Fledge::Sbom::SOURCE) }
  end
end
