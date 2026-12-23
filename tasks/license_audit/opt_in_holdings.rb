# frozen_string_literal: true

class LicenseAudit
  # Whether a runtime holds what docs/reference/licensing.md says of the
  # components that its Outfit ruby holds and Outfit rules "opt-in only".
  class OptInHoldings
    RULE = "outfit-library"

    # The licenses that have whoever gives a component to others give its
    # source too: the GPL, the LGPL, and the AGPL.
    SOURCED = /\b[AL]?GPL-/

    # +components+ are the ruby's (OutfitRuby#opt_in_only), and +sbom+ the
    # path of the bill that lists them. +files+ are the runtime's, as the
    # audit names them and as that bill does: a library in an Android
    # runtime's AAR is AAR!ENTRY, which is no path in the tree.
    def initialize(components, files:, sbom:)
      @components = components
      @files = files
      @sbom = sbom
    end

    # What is missing, as [rule, path, message]: each file and folder of
    # source that the bill gives for a component; the source of each
    # component that may be taken under a license that asks for it (SOURCED),
    # when the bill gives none; and each component of +named+, the ids runtime/licenses.yml's
    # outfit_lgpl names, that the bill lacks.
    def problems(named)
      found = @components.flat_map { |component| file_problems(component) + source_problems(component) }
      found + (named - @components.map(&:id)).map do |id|
        [RULE, @sbom, "lists no opt-in only component #{id}, which runtime/licenses.yml's outfit_lgpl names"]
      end
    end

    private def file_problems(component)
      ((component.linked | component.contents) - @files).map do |path|
        [RULE, path, "is missing, though Outfit's SBOM says #{component.name} is there"]
      end
    end

    private def source_problems(component)
      source = component.source
      return unsourced(component) unless source
      return [] if @files.any? { |path| path.start_with?(source) }

      [[RULE, source, "is missing, though Outfit's SBOM says #{component.name}'s source is there"]]
    end

    private def unsourced(component)
      return [] unless component.license.match?(SOURCED)

      [[RULE, @sbom, "lists no source of #{component.name}, which is under #{component.license}"]]
    end
  end
end
