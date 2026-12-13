# frozen_string_literal: true

require "digest"
require "json"

class LicenseAudit
  # The ruby a runtime takes from Outfit (ADR 110) whole, whose files
  # Outfit's license audit holds to Outfit's rulings (ADR 111), so that
  # Fledge's audit judges only what Fledge adds to it. Outfit's notices
  # and SBOM, which its release publishes beside the ruby, and which its
  # archive has in notices/, move to FOLDER in the runtime, which
  # Fledge's notices name; everything else of Outfit's keeps its path.
  #
  # A file is Outfit's when Outfit's SBOM lists its path with its
  # SHA-256, and the SBOM is Outfit's when its SHA-256 is the one the
  # pin in runtime/sources.yml lists, from Outfit's SHA256SUMS:
  # so the audit takes nothing on the say of a file in the tree alone,
  # and a file Fledge changed, such as the runtime's bin/ruby, is
  # Fledge's to account for. A symbolic link is Outfit's when it leads
  # to a file of Outfit's: Outfit's SBOM lists files only.
  class OutfitRuby
    # Where a runtime keeps Outfit's notices and SBOM.
    FOLDER = "notices/outfit"
    # The SPDX id by which Fledge's SBOM refers to Outfit's.
    DOCUMENT = "DocumentRef-outfit-ruby"

    # Outfit's ruby in the runtime tree at +tree+, by the pin of
    # +sources+ (runtime/sources.yml) for +platform+'s default ruby, or
    # with +copyleft+ its opt-in ruby; or nil when the platform's ruby
    # pin says its ruby is another build.
    def self.in(tree, sources:, platform:, copyleft:)
      return nil unless sources.dig("ruby", "platforms", platform, "build") == "outfit"

      new(tree, sources.dig("outfit", "platforms", platform, copyleft ? "optin" : "default") ||
        raise(ArgumentError, "runtime/sources.yml's outfit pin has no #{copyleft ? 'optin' : 'default'} ruby for #{platform}"))
    end

    # The path in a runtime of the file at +path+ in Outfit's ruby: what
    # Outfit keeps in notices/, such as the source of its LGPL libraries,
    # a runtime keeps in FOLDER, and every other file keeps its path.
    def self.app_path(path)
      path.start_with?("notices/") ? path.sub("notices/", "#{FOLDER}/") : path
    end

    # Outfit's ruby in +tree+, from the release whose files +pin+ lists:
    # the ruby's url and sha256, and those of its notices and sbom.
    def initialize(tree, pin)
      @tree = tree
      @pin = pin
    end

    # Each of +files+ (paths in the tree) that is Outfit's, with its SPDX
    # id in Outfit's SBOM, or for a link the id of the file it leads to;
    # nil for Outfit's notices and SBOM themselves. Empty when the tree
    # has no SBOM that is Outfit's (#problems).
    def vouched(files)
      return {} unless (listed = listing)

      files.each_with_object({}) do |path, found|
        next found[path] = nil if [notices, sbom].include?(path)

        file = File.symlink?(File.join(@tree, path)) ? link_target(path) : path
        entry = file && listed[outfit_path(file)]
        found[path] = entry.fetch(:id) if entry && sha256(file) == entry.fetch(:sha256)
      end
    end

    # What keeps the audit from taking Outfit's word for its files: each
    # of its notices and SBOM that the tree lacks, or has with another
    # SHA-256 than the pin's, as [rule, path, message].
    def problems
      [[notices, @pin.fetch("notices")], [sbom, @pin.fetch("sbom")]].filter_map do |path, file|
        next ["outfit", path, "is missing: a runtime keeps Outfit's notices and SBOM in #{FOLDER}"] unless File.file?(File.join(@tree, path))

        found = sha256(path)
        ["outfit", path, "has SHA-256 #{found}, not the #{file.fetch('sha256')} of Outfit's release"] unless found == file.fetch("sha256")
      end
    end

    # What keeps the runtime from holding each of +libraries+, the LGPL
    # libraries runtime/licenses.yml's outfit_lgpl lists for this ruby,
    # where the licensing page says: the library's file, and the folder
    # of its source, as [rule, path, message].
    def library_problems(libraries)
      libraries.flat_map do |library|
        folder = OutfitRuby.app_path(library.fetch("source"))
        [
          ([library.fetch("file"), "a file"] unless File.file?(File.join(@tree, library.fetch("file")))),
          ([folder, "a folder"] unless File.directory?(File.join(@tree, folder))),
        ].compact.map do |path, kind|
          ["outfit-library", path, "is missing, though runtime/licenses.yml says this ruby holds #{library.fetch('name')} there (#{kind})"]
        end
      end
    end

    # Outfit's SBOM as SPDX 2.3's external document reference, by which
    # Fledge's SBOM refers to the files and packages it describes.
    def external_reference
      {
        "externalDocumentId" => DOCUMENT,
        "spdxDocument" => document.fetch("documentNamespace"),
        "checksum" => { "algorithm" => "SHA1", "checksumValue" => Digest::SHA1.file(File.join(@tree, sbom)).hexdigest },
      }
    end

    # The SPDX id, in Fledge's SBOM, of the ruby Outfit's SBOM describes.
    def package
      described = document.fetch("relationships").find { |relationship| relationship.fetch("relationshipType") == "DESCRIBES" }
      "#{DOCUMENT}:#{described.fetch('relatedSpdxElement')}"
    end

    # The path of Outfit's notices in the runtime.
    def notices = "#{FOLDER}/NOTICES.txt"

    # The path of Outfit's SBOM in the runtime.
    def sbom = "#{FOLDER}/sbom.spdx.json"

    # Where Outfit's release publishes the notices and the SBOM.
    def urls = [@pin.fetch("notices").fetch("url"), @pin.fetch("sbom").fetch("url")]

    # Each file Outfit's SBOM lists, by its path in Outfit's tree, with
    # its SPDX id and SHA-256; nil when the SBOM is not Outfit's.
    private def listing
      return nil unless problems.empty?

      document.fetch("files").to_h do |file|
        sha = file.fetch("checksums").find { |checksum| checksum.fetch("algorithm") == "SHA256" }.fetch("checksumValue")
        [file.fetch("fileName").delete_prefix("./"), { id: "#{DOCUMENT}:#{file.fetch('SPDXID')}", sha256: sha }]
      end
    end

    private def document
      @document ||= JSON.parse(File.read(File.join(@tree, sbom)))
    end

    # The path in Outfit's tree of the file at +path+ in the runtime.
    private def outfit_path(path)
      path.start_with?("#{FOLDER}/") ? "notices/#{path.delete_prefix("#{FOLDER}/")}" : path
    end

    # The file in the tree that the symbolic link at +path+ leads to, or
    # nil when it leads out of the tree or to another link.
    private def link_target(path)
      full = File.join(@tree, path)
      target = File.expand_path(File.readlink(full), File.dirname(full))
      target.delete_prefix("#{@tree}/") if target.start_with?("#{@tree}/") && File.file?(target) && !File.symlink?(target)
    end

    private def sha256(path)
      Digest::SHA256.file(File.join(@tree, path)).hexdigest
    end
  end
end
