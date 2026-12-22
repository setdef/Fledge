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
  # as the default ruby, and that of its tree in +optin+ as the opt-in
  # ruby, and returns +path+.
  def self.sources(path, trees, optin = trees)
    pins = YAML.safe_load_file(LicenseAudit::SOURCES)
    pins["outfit"] = { "platforms" => trees.to_h { |platform, tree| [platform, { "default" => tree.pin, "optin" => optin.fetch(platform).pin }] } }
    File.write(path, YAML.dump(pins))
    path
  end

  # Outfit's ruby with +files+, which are paths in it mapped to their
  # bytes, in the runtime tree at +tree+, in its +folder+. Each of
  # +components+ is a component its SBOM lists as opt-in only, a Hash of
  # its "id", "name", "license", the "linked" files that hold it, and the
  # folder of its "source".
  def initialize(tree, files = {}, folder: "", components: [])
    @tree = tree
    @files = files
    @folder = folder
    @components = components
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
      { "SPDXID" => file_id(path), "fileName" => "./#{path}", "checksums" => checksums }
    end
    linked = @components.flat_map { |component| component.fetch("linked") } - @files.keys
    files += linked.map { |path| { "SPDXID" => file_id(path), "fileName" => "./#{path}", "checksums" => [{ "algorithm" => "SHA256", "checksumValue" => "0" * 64 }] } }
    ruby = { "SPDXID" => "SPDXRef-Outfit-ruby", "name" => "ruby", "licenseConcluded" => "Ruby OR BSD-2-Clause" }
    { "spdxVersion" => "SPDX-2.3", "documentNamespace" => NAMESPACE, "packages" => [ruby, *packages], "files" => files, "relationships" => relationships }
  end

  private def file_id(path) = "SPDXRef-File-#{path.tr('/+', '--')}"

  private def packages
    @components.flat_map do |component|
      common = { "downloadLocation" => "https://example.invalid/#{component.fetch('id')}", "licenseConcluded" => component.fetch("license") }
      [
        { "SPDXID" => "SPDXRef-Package-#{component.fetch('id')}", "name" => component.fetch("name") }.merge(common),
        { "SPDXID" => "SPDXRef-Package-#{component.fetch('id')}-source", "name" => "source", "comment" => "Ships as: #{component.fetch('source')}, in every app" }.merge(common),
      ]
    end
  end

  private def relationships
    linked = @components.flat_map do |component|
      component.fetch("linked").map { |path| [file_id(path), "STATIC_LINK", "SPDXRef-Package-#{component.fetch('id')}"] }
    end
    [["SPDXRef-DOCUMENT", "DESCRIBES", "SPDXRef-Outfit-ruby"], *linked].map do |from, type, to|
      { "spdxElementId" => from, "relationshipType" => type, "relatedSpdxElement" => to }
    end
  end

  private def put(path, bytes)
    full = File.join(@tree, path)
    FileUtils.mkdir_p(File.dirname(full))
    File.binwrite(full, bytes)
  end
end
