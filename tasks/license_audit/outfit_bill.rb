# frozen_string_literal: true

require_relative "../../lib/fledge/license_policy"

class LicenseAudit
  # What Outfit's SBOM says of its ruby: the components only an opt-in ruby
  # may hold, and the license of each gem. Paths are the SBOM's, which are
  # paths in Outfit's ruby.
  class OutfitBill
    # A component Outfit rules "opt-in only": its SBOM +id+, +name+, and
    # +license+; the files its code is +linked+ into; every file it
    # +contents+; and the folder of its +source+, or nil.
    Component = Data.define(:id, :name, :license, :linked, :contents, :source) do
      # The files that hold its code, or, for one that is linked into
      # none, such as a data file, the files it is.
      def files = linked.empty? ? contents : linked
    end

    PACKAGE = "SPDXRef-Package-"
    SOURCE = "-source"

    # The SBOM +document+, parsed.
    def initialize(document)
      @document = document
    end

    # Each component Outfit rules "opt-in only", but the published source
    # of one, and the ruby the SBOM describes, which holds them all. With +beside+, the names of the packages of the platform's
    # default ruby, also each one that only this ruby holds and whose
    # license Fledge::LicensePolicy has no ruling on: a default ruby holds
    # only what is ruled "both".
    def opt_in_only(beside: nil)
      libraries = packages.reject { |package| package.fetch("SPDXID").end_with?(SOURCE) || described.include?(package.fetch("SPDXID")) }
      libraries.select { |package| opt_in?(package, beside) }.map { |package| component(package) }
    end

    def package_names = packages.map { |package| package.fetch("name") }

    # Each package's name and license, in the SBOM's order.
    def licenses = packages.map { |package| package.values_at("name", "licenseConcluded") }

    # The name Outfit gives the SBOM, which says which ruby it lists.
    def name = @document.fetch("name", "")

    # The license of each gem, by the gem's name.
    def gem_licenses
      gems = packages.select { |package| package.fetch("SPDXID").start_with?("#{PACKAGE}gem-") }
      gems.to_h { |package| [package.fetch("name").sub(/ \(.*/, ""), package.fetch("licenseConcluded")] }
    end

    private def packages = @document.fetch("packages", [])

    private def opt_in?(package, beside)
      ruling = Fledge::LicensePolicy.ruling(package.fetch("licenseConcluded"))
      return ruling == :opt_in_only if ruling || !beside

      !beside.include?(package.fetch("name"))
    end

    private def component(package)
      id = package.fetch("SPDXID")
      Component.new(id: id.delete_prefix(PACKAGE), name: package.fetch("name")[/\A.+?(?=,| for | \(|\z)/],
        license: package.fetch("licenseConcluded"), linked: linked_into(id), contents: contained(id), source: source_of(package))
    end

    # Outfit's SBOM lists the source of a library as a package of its own,
    # downloaded from where the library was, whose comment says which
    # folder it ships as.
    private def source_of(package)
      download = package.fetch("downloadLocation")
      source = packages.find { |other| other.fetch("SPDXID").end_with?(SOURCE) && other.fetch("downloadLocation") == download }
      source && source.fetch("comment", "")[%r{\AShips as: (notices/sources/[^/ ,]+/)}, 1]
    end

    private def described
      relationships.filter_map { |_from, kind, target| target if kind == "DESCRIBES" }
    end

    private def linked_into(id)
      relationships.filter_map { |from, kind, target| paths[from] if kind == "STATIC_LINK" && target == id }
    end

    private def contained(id)
      relationships.filter_map { |from, kind, target| paths[target] if kind == "CONTAINS" && from == id }
    end

    private def relationships
      @relationships ||= @document.fetch("relationships").map { |each| each.values_at("spdxElementId", "relationshipType", "relatedSpdxElement") }
    end

    private def paths
      @paths ||= @document.fetch("files").to_h { |file| [file.fetch("SPDXID"), file.fetch("fileName").delete_prefix("./")] }
    end
  end
end
