# frozen_string_literal: true

require_relative "../../lib/fledge/license_policy"

class LicenseAudit
  # Whether the ruby of a default runtime is one that every app may hold:
  # Outfit's default ruby, with nothing in it but what Outfit rules
  # "both" (ADR 111).
  #
  # The audit leaves Outfit's files to Outfit's audit, but which ruby a
  # runtime took is Fledge's to answer for: a pin that lists an opt-in ruby
  # as a default one would put it in the app of every project that never
  # chose it. So this reads what Outfit's SBOM lists, and refuses a
  # license Outfit hasn't ruled on too, since Fledge can't tell that it is
  # ruled "both".
  class DefaultRuby
    RULE = "outfit-default"

    # What Outfit puts in the names of an opt-in ruby's files, and in the
    # name of its SBOM.
    OPT_IN = /[_-]optin(?![a-z])/

    # +outfit+ is the runtime's OutfitRuby.
    def initialize(outfit)
      @outfit = outfit
    end

    # What keeps the ruby out of a default runtime, as [rule, path,
    # message].
    def problems
      (origins + components).map { |message| [RULE, @outfit.sbom, "#{message}, and this is a default runtime"] }
    end

    private def origins
      @outfit.names.grep(OPT_IN).map { |name| "comes from #{name}, an opt-in ruby's" }
    end

    private def components
      @outfit.licenses.filter_map do |name, license|
        ruling = Fledge::LicensePolicy.ruling(license)
        "#{name} is #{license}, which #{(ruling == :opt_in_only) ? 'Outfit rules opt-in only' : 'Outfit has no ruling on'}" unless ruling == :both
      end
    end
  end
end
