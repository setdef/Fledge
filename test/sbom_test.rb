# frozen_string_literal: true

require_relative "test_helper"
require "json"
require "yaml"

# Fledge::Sbom: what fledge build reads of the software bill of materials
# a runtime and an app hold. test/license_audit_test.rb reads the one the
# license audit writes.
class SbomTest < Minitest::Test
  def sbom(*packages)
    rows = packages.map { |id, name, license| { "SPDXID" => "SPDXRef-Package-#{id}", "name" => name, "licenseConcluded" => license } }
    Fledge::Sbom.new(JSON.generate("packages" => rows), "the runtime")
  end

  # The licenses that ask for source, the LGPL and the CPL, count; a
  # notice-only one, an exception's, the runtime itself, and the CA
  # bundle's file-level one, which every runtime has, don't.
  def test_names_each_copyleft_component_with_its_license
    held = sbom(
      ["runtime", "fledge-runtime-x86_64-linux-copyleft", "NOASSERTION"],
      ["zlib", "zlib, compiled into Ruby's zlib extension", "Zlib"],
      ["gcc-runtime", "GCC's runtime library (libgcc)", "GPL-3.0-or-later WITH GCC-exception-3.1"],
      ["ca-certificates", "Mozilla's CA certificates, as curl publishes them", "MPL-2.0"],
      ["libxcrypt", "libxcrypt, which backs String#crypt", "LGPL-2.1-or-later"],
      ["nsis", "NSIS, whose makensis makes an app's setup program", "Zlib AND bzip2-1.0.6 AND CPL-1.0"],
      ["libxcrypt-source", "libxcrypt's source code, as its authors released it", "LGPL-2.1-or-later"],
    ).copyleft

    assert_equal ["libxcrypt (LGPL-2.1-or-later)", "NSIS (Zlib AND bzip2-1.0.6 AND CPL-1.0)"], held.map(&:to_s)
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
