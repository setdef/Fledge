# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require "fledge/entry"
require "fledge/runtime_join"

# An archive of Outfit's ruby and the kit of a Linux runtime built on it,
# small, and with everything that Fledge::RuntimeJoin fits to a ruby: the
# folder of its standard library, the address of its release, and its bill
# of materials. The kit's programs load lib/libruby.so.4.1, a link, as
# Linux's do.
class OutfitPair
  TOP = "fledge-runtime-x86_64-linux"
  LIBRUBY = "SPDXRef-File-libruby"
  CHECKSUMS = [{ "algorithm" => "SHA256", "checksumValue" => "0" * 64 }].freeze

  # The address of the archive +name+ of the +release+ of outfit-rb/builds.
  def self.url(release, name = "ruby-4.1.0.x86_64_linux.tar.gz")
    "https://github.com/outfit-rb/builds/releases/download/v#{release}/#{name}"
  end

  # +dir+ is the folder the archives are written in.
  def initialize(dir)
    @dir = dir
  end

  # Writes Outfit's archive for the ruby at +url+, whose standard library is
  # in +library+ and whose libruby is +libruby+. +notices+ is the text of
  # its notices, and +more+ holds entries that come after the rest, a +nil+
  # taking away the one of its path.
  def outfit(url = OutfitPair.url("1.0.0"), library: "4.1.0", libruby: "libruby.so.4.1.0", notices: "Outfit's notices\n", more: {})
    files = {
      "bin/ruby" => "Outfit's ruby\n",
      "lib/#{libruby}" => "libruby\n",
      "lib/libruby.so.4.1" => { link: libruby },
      "lib/ruby/#{library}/rubygems.rb" => "module Gem; end\n",
      "notices/NOTICES.txt" => notices,
      "notices/sbom.spdx.json" => JSON.generate(outfit_bill(url, "lib/#{libruby}")),
    }
    pack("outfit-#{Digest::SHA256.hexdigest(url)[0, 8]}/#{File.basename(url)}", "ruby-x86_64_linux", files.merge(more).compact)
  end

  # Outfit's bill of the ruby at +url+, whose libruby is at +libruby+.
  def outfit_bill(url, libruby)
    {
      "documentNamespace" => "#{url}/bill",
      "packages" => [{ "SPDXID" => "SPDXRef-Ruby-#{File.basename(File.dirname(url))}", "name" => "ruby", "licenseConcluded" => "Ruby" }],
      "files" => [{ "fileName" => "./#{libruby}", "SPDXID" => "SPDXRef-File-#{File.basename(libruby)}", "checksums" => CHECKSUMS }],
      "relationships" => [
        { "spdxElementId" => "SPDXRef-DOCUMENT", "relationshipType" => "DESCRIBES", "relatedSpdxElement" => "SPDXRef-Ruby-#{File.basename(File.dirname(url))}" },
      ],
    }
  end

  # Writes the kit built on the archive at +outfit+, which outfit-rb
  # publishes at +url+, and returns its path. +fit+ is what its manifest
  # says fits it, or nil for a kit that doesn't say; +bill+ and +notices+
  # stand for its documents.
  def kit(outfit, url = OutfitPair.url("1.0.0"), name: "kit.tar.gz", fit: self.fit, bill: self.bill(outfit, url), notices: self.notices(url), more: {})
    pair = { "outfit" => { "url" => url, "sha256" => Digest::SHA256.file(outfit).hexdigest }, "fit" => fit }.compact
    files = {
      "launcher" => { bytes: "launcher\n", mode: 0o755 },
      "bin/ruby" => { bytes: "Fledge's ruby\n", mode: 0o755 },
      "lib/ruby/4.1.0/rubygems/defaults/operating_system.rb" => "# Fledge's RubyGems defaults\n",
      Fledge::RuntimeJoin::Fitting::TEXT => notices,
      Fledge::Sbom::PATH => bill,
      Fledge::RuntimeJoin::MANIFEST => JSON.generate(pair),
    }
    pack(name, TOP, files.merge(more).compact)
  end

  def fit
    { "library" => "4.1.0", "loads" => { LIBRUBY => "lib/libruby.so.4.1" } }
  end

  # The kit's bill of materials, as the license audit writes it of a
  # runtime on the archive at +outfit+.
  def bill(outfit, url)
    referred = Fledge::Archive.read(outfit, "ruby-x86_64_linux/notices/sbom.spdx.json")
    Fledge::RuntimeJoin::Bill.text({
      "name" => TOP,
      "documentNamespace" => "https://github.com/setdef/Fledge/spdx/#{TOP}-c0ffee-#{Digest::SHA256.file(outfit).hexdigest[0, 16]}",
      "externalDocumentRefs" => [
{
        "externalDocumentId" => "DocumentRef-outfit-ruby",
        "spdxDocument" => JSON.parse(referred).fetch("documentNamespace"),
        "checksum" => { "algorithm" => "SHA1", "checksumValue" => Digest::SHA1.hexdigest(referred) },
      },
],
      "packages" => [{ "SPDXID" => "SPDXRef-Package-fledge", "name" => "Fledge", "licenseConcluded" => "MIT" }],
      "files" => [{ "SPDXID" => "SPDXRef-File-defaults", "fileName" => "./lib/ruby/4.1.0/rubygems/defaults/operating_system.rb", "checksums" => CHECKSUMS }],
      "relationships" => [
        relationship("SPDXRef-DOCUMENT", "DESCRIBES", "SPDXRef-Package-runtime"),
        relationship("SPDXRef-Package-runtime", "CONTAINS", "DocumentRef-outfit-ruby:SPDXRef-Ruby-#{File.basename(File.dirname(url))}"),
        relationship("SPDXRef-File-ruby", "DYNAMIC_LINK", "DocumentRef-outfit-ruby:#{LIBRUBY}"),
      ],
    })
  end

  def notices(url)
    base = url.delete_suffix(".tar.gz")
    <<~TEXT
      The ruby in this runtime is Outfit's, whose notices are also at

        #{base}.notices.txt
        #{base}.spdx.json

      Ships as: lib/ruby/4.1.0/rubygems/defaults/operating_system.rb
    TEXT
  end

  private def relationship(from, type, to)
    { "spdxElementId" => from, "relationshipType" => type, "relatedSpdxElement" => to }
  end

  # Packs +files+ (a path to its text, or to a Hash of its bytes and mode,
  # or its link) under +top+, saying in its headers what the disk here may
  # not keep. The same files are the same archive each time, bytes and all.
  private def pack(name, top, files)
    path = File.join(@dir, name)
    packed = ((@packed ||= {})[[name, files]] ||= File.binread(write(name, top, files)))
    File.binwrite(path, packed)
    path
  end

  private def write(name, top, files)
    folder = File.join(@dir, "#{name}-files", top)
    known = files.to_h { |path, file| [path, entry(path, file)] }
    FileUtils.rm_rf(folder)
    FileUtils.mkdir_p([folder, File.dirname(File.join(@dir, name))])
    known.each_value { |each| each.write_into(folder) unless each.type == :symlink && Gem.win_platform? }
    Fledge::Archive.pack(folder, to: File.join(@dir, name), known:)
  end

  private def entry(path, file)
    return Fledge::Entry.file(path, file) if file.is_a?(String)

    file[:link] ? Fledge::Entry.symlink(path, file[:link]) : Fledge::Entry.file(path, file.fetch(:bytes), mode: file.fetch(:mode))
  end
end
