# frozen_string_literal: true

require "digest"
require "json"
require_relative "../../lib/fledge/runtime_contents"
require_relative "opt_in_terms"
require_relative "outfit_bill"
require_relative "phone_app"

class LicenseAudit
  # The ruby a runtime takes from Outfit (ADR 110) whole, whose files
  # Outfit's license audit holds to Outfit's rulings (ADR 111), so that
  # Fledge's audit judges only what Fledge adds to it. Outfit's notices
  # and SBOM, which its release publishes beside the ruby, and which its
  # archive has in notices/, move to FOLDER in the runtime, which
  # Fledge's notices name; everything else of Outfit's keeps its path in
  # the folder the runtime keeps its ruby in, which is the runtime's own
  # on macOS and Linux and ruby/ on Windows (OutfitRuby.app_path).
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
    # with +opt_in+ its opt-in ruby, in the tree's folder +folder+
    # (OutfitRuby.app_path).
    def self.in(tree, sources:, platform:, opt_in:, folder: "")
      new(tree, sources.dig("outfit", "platforms", platform, opt_in ? "optin" : "default") ||
        raise(ArgumentError, "runtime/sources.yml's outfit pin has no #{opt_in ? 'optin' : 'default'} ruby for #{platform}"), folder:)
    end

    # The path in a runtime of the file at +path+ in Outfit's ruby: what
    # Outfit keeps in notices/, such as the source of its LGPL libraries,
    # a runtime keeps in FOLDER, the description of the ruby is at the
    # runtime's top, where fledge build reads it, and every other file
    # keeps its path in +folder+, such as <tt>ruby/</tt> in a Windows
    # runtime.
    def self.app_path(path, folder: "")
      return path.sub("notices/", "#{FOLDER}/") if path.start_with?("notices/")

      (path == Fledge::RuntimeContents::DESCRIPTION) ? path : "#{folder}#{path}"
    end

    # Outfit's ruby in +tree+, from the release whose files +pin+ lists:
    # the ruby's url and sha256, and those of its notices and sbom, kept
    # in the tree's folder +folder+ (OutfitRuby.app_path).
    def initialize(tree, pin, folder: "")
      @tree = tree
      @pin = pin
      @folder = folder
    end

    # Each of +files+ (paths in the tree) that is Outfit's, with its SPDX
    # id in Outfit's SBOM, or for a link the id of the file it leads to;
    # nil for Outfit's notices and SBOM themselves. Empty when the tree
    # has no SBOM that is Outfit's (#problems). A file inside an archive
    # (an Android runtime's AAR) is named as the audit names it, and its
    # bytes are in +archived+, by that name.
    def vouched(files, archived: {})
      return {} unless (listed = listing)

      files.each_with_object({}) do |path, found|
        next found[path] = nil if [notices, sbom].include?(path)

        file = File.symlink?(File.join(@tree, path)) ? link_target(path) : path
        entry = file && listed[file]
        found[path] = entry.fetch(:id) if entry && sha256(file, archived) == entry.fetch(:sha256)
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

    # The components of this ruby that Outfit rules "opt-in only"
    # (OutfitBill#opt_in_only), with their paths in the runtime; none when
    # the SBOM is not Outfit's (#problems).
    def opt_in_only(beside: nil)
      return [] unless problems.empty?

      bill.opt_in_only(beside:).map do |component|
        component.with(linked: component.linked.map { |path| app_path(path) }, contents: component.contents.map { |path| app_path(path) },
          source: component.source && app_path(component.source))
      end
    end

    # #opt_in_only, with the paths each component's files have in an app
    # made from the runtime (PhoneApp).
    def opt_in_only_in_app(beside: nil)
      app = PhoneApp.new(@tree)
      opt_in_only(beside:).map { |component| component.with(linked: app.paths(component.linked), contents: app.paths(component.contents)) }
    end

    # The names of the packages of Outfit's SBOM.
    def package_names = bill.package_names

    # The license Outfit's SBOM gives each gem, by the gem's name.
    def gem_licenses = bill.gem_licenses

    # What keeps the runtime from holding what docs/reference/licensing.md
    # says of this ruby, as [rule, path, message]: each file and folder of
    # source that Outfit's SBOM gives for a component it rules "opt-in
    # only" and the runtime lacks; each such component whose license asks
    # for its source (OptInTerms) and has none; and each component of
    # +named+, the ids runtime/licenses.yml's outfit_lgpl names, that the
    # SBOM lacks. +files+ are the runtime's, as the audit names them and as
    # the SBOM does: a library in an Android runtime's AAR is AAR!ENTRY,
    # which is no path in the tree.
    def component_problems(named, files)
      return [] unless problems.empty?

      components = opt_in_only
      found = components.flat_map { |component| file_problems(component, files) + source_problems(component, files) }
      found + (named - components.map(&:id)).map do |id|
        ["outfit-library", sbom, "lists no opt-in only component #{id}, which runtime/licenses.yml's outfit_lgpl names"]
      end
    end

    private def file_problems(component, files)
      ((component.linked | component.contents) - files).map do |path|
        ["outfit-library", path, "is missing, though Outfit's SBOM says #{component.name} is there"]
      end
    end

    private def source_problems(component, files)
      source = component.source
      unless source
        return [] unless OptInTerms.asks_source?(component.license)

        return [["outfit-library", sbom, "lists no source of #{component.name}, which is under #{component.license}"]]
      end
      return [] if files.any? { |path| path.start_with?(source) }

      [["outfit-library", source, "is missing, though Outfit's SBOM says #{component.name}'s source is there"]]
    end

    private def bill
      @bill ||= OutfitBill.new(document)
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

    # Each file Outfit's SBOM lists, by its path in the runtime, with
    # its SPDX id and SHA-256; nil when the SBOM is not Outfit's.
    private def listing
      return nil unless problems.empty?

      document.fetch("files").to_h do |file|
        sha = file.fetch("checksums").find { |checksum| checksum.fetch("algorithm") == "SHA256" }.fetch("checksumValue")
        [app_path(file.fetch("fileName").delete_prefix("./")), { id: "#{DOCUMENT}:#{file.fetch('SPDXID')}", sha256: sha }]
      end
    end

    private def document
      @document ||= JSON.parse(File.read(File.join(@tree, sbom)))
    end

    # The path in this runtime of the file at +path+ in Outfit's ruby.
    private def app_path(path) = OutfitRuby.app_path(path, folder: @folder)

    # The file in the tree that the symbolic link at +path+ leads to, or
    # nil when it leads out of the tree or to another link.
    private def link_target(path)
      full = File.join(@tree, path)
      target = File.expand_path(File.readlink(full), File.dirname(full))
      target.delete_prefix("#{@tree}/") if target.start_with?("#{@tree}/") && File.file?(target) && !File.symlink?(target)
    end

    private def sha256(path, archived = {})
      bytes = archived[path]
      bytes ? Digest::SHA256.hexdigest(bytes) : Digest::SHA256.file(File.join(@tree, path)).hexdigest
    end
  end
end
