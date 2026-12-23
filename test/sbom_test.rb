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
      ["libxcrypt", "libxcrypt, which backs String#crypt", "LGPL-2.1-or-later"],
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
      ["libxcrypt", "libxcrypt, which backs String#crypt", "LGPL-2.1-or-later"],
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
    ["", "not JSON", "{}", "[]"].each do |text|
      error = assert_raises(Fledge::Error, text) { Fledge::Sbom.new(text, "dist/Player") }
      assert_equal "dist/Player's notices/sbom.spdx.json is damaged: it is not the software bill of materials Fledge wrote", error.message
    end
  end

  # Fledge::Sbom tells a component's published source by its identifier.
  def test_the_license_map_marks_each_published_source_in_its_identifier
    components = YAML.safe_load_file(File.expand_path("../runtime/licenses.yml", __dir__)).fetch("components")
    sources = components.select { |entry| entry.fetch("kind") == "source" }

    refute_empty sources
    assert_equal sources, components.select { |entry| entry.fetch("id").end_with?(Fledge::Sbom::SOURCE) }
  end
end
