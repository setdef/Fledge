# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require "yaml"
require_relative "../../tasks/license_audit"

# Outfit's ruby in a runtime tree that a test of the license audit
# audits (LicenseAudit::OutfitRuby): the files a test gives it, with
# Outfit's notices and an SBOM that lists each, as Outfit's release
# writes them, in the folder where a runtime keeps them, and a pin of
# runtime/sources.yml that holds their SHA-256s. What a test writes into
# the tree besides is Fledge's to account for.
class OutfitTree
  NAMESPACE = "https://github.com/outfit-rb/builds/spdx/ruby-x86_64_linux-test"
  NOTICES = "The ruby in this folder\n"

  # Writes into the file +path+ the runtime/sources.yml whose outfit pin
  # has, for each platform of +trees+, the pin of that platform's tree
  # as the default ruby and as the opt-in ruby, and returns +path+.
  def self.sources(path, trees)
    pins = YAML.safe_load_file(LicenseAudit::SOURCES)
    pins["outfit"] = { "platforms" => trees.transform_values { |tree| { "default" => tree.pin, "optin" => tree.pin } } }
    File.write(path, YAML.dump(pins))
    path
  end

  # Outfit's ruby with +files+, which are paths in it mapped to their
  # bytes, in the runtime tree at +tree+, in its +folder+.
  def initialize(tree, files = {}, folder: "")
    @tree = tree
    @files = files
    @folder = folder
  end

  # Writes Outfit's files, notices, and SBOM into the tree, and returns
  # the pin that lists the notices and SBOM.
  def write
    entries.each { |path, bytes| put(path, bytes) }
    pin
  end

  # Every file Outfit's ruby brings into the runtime, by its path there:
  # its files, its notices, and its SBOM.
  def entries
    @files.to_h { |path, bytes| [LicenseAudit::OutfitRuby.app_path(path, folder: @folder), bytes] }
      .merge("notices/outfit/NOTICES.txt" => NOTICES, "notices/outfit/sbom.spdx.json" => JSON.generate(sbom))
  end

  # The pin of the outfit pin of runtime/sources.yml for this ruby.
  def pin
    {
      "url" => "https://example.invalid/ruby.tar.gz",
      "sha256" => "0" * 64,
      "notices" => { "url" => "https://example.invalid/ruby.notices.txt", "sha256" => Digest::SHA256.hexdigest(NOTICES) },
      "sbom" => { "url" => "https://example.invalid/ruby.spdx.json", "sha256" => Digest::SHA256.hexdigest(JSON.generate(sbom)) },
    }
  end

  # Writes runtime/sources.yml, with this ruby as the default and the
  # opt-in ruby of each of +platforms+, into the file +path+, and
  # returns it.
  def sources(path, platforms: %w[x86_64-linux])
    OutfitTree.sources(path, platforms.to_h { |platform| [platform, self] })
  end

  # The SBOM Outfit's release writes for the ruby: every file, by its
  # path in the ruby's folder, with its checksums.
  def sbom
    files = @files.map do |path, bytes|
      checksums = [
        { "algorithm" => "SHA1", "checksumValue" => Digest::SHA1.hexdigest(bytes) },
        { "algorithm" => "SHA256", "checksumValue" => Digest::SHA256.hexdigest(bytes) },
      ]
      { "SPDXID" => "SPDXRef-File-#{path.tr('/+', '--')}", "fileName" => "./#{path}", "checksums" => checksums }
    end
    described = { "spdxElementId" => "SPDXRef-DOCUMENT", "relationshipType" => "DESCRIBES", "relatedSpdxElement" => "SPDXRef-Outfit-ruby" }
    ruby = { "SPDXID" => "SPDXRef-Outfit-ruby", "name" => "ruby", "licenseConcluded" => "Ruby OR BSD-2-Clause" }
    { "spdxVersion" => "SPDX-2.3", "documentNamespace" => NAMESPACE, "packages" => [ruby], "files" => files, "relationships" => [described] }
  end

  private def put(path, bytes)
    full = File.join(@tree, path)
    FileUtils.mkdir_p(File.dirname(full))
    File.binwrite(full, bytes)
  end
end
