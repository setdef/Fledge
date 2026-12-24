# frozen_string_literal: true

require_relative "outfit_ruby"

class LicenseAudit
  # The README.txt of a source bundle: the folders of source it holds, and
  # where the source is that the runtime's Outfit ruby carries and the
  # bundle doesn't hold.
  class SourceReadme
    # The README of the bundle of the runtime of +platform+, or its opt-in
    # runtime with +opt_in+, built at +commit+, that holds +folders+
    # (SourceFolder). +outfit+ is the runtime's OutfitRuby.
    def initialize(platform:, opt_in:, commit:, folders:, outfit:)
      @platform = platform
      @opt_in = opt_in
      @commit = commit
      @folders = folders
      @outfit = outfit
    end

    def text
      <<~README
        Source code that Fledge publishes beside its #{@platform}#{' opt-in' if @opt_in}
        runtime: that of the components listed here, whose licenses ask that
        their source be available. Each folder holds one component's source,
        its license, and BUILD.txt, which says how the runtime's copy was
        built and how to replace it.#{carried_too}

        #{@folders.map(&:listing).join("\n")}
        #{rest}
        Fledge: https://github.com/setdef/Fledge (#{@commit})
      README
    end

    private def carried_too
      return "" unless @opt_in

      "\n\nThe runtime, and every app built with it, also carries each folder under\nsources/ in notices/sources/."
    end

    # Where the source is that the bundle lacks, and where Outfit's release
    # publishes it; nothing when the bundle holds every folder of it.
    private def rest
      held = @folders.map { |folder| "notices/#{folder.path}" }
      lacking = @outfit.source_folders - held
      return "" if lacking.empty?

      <<~REST

        The rest of the source that Outfit's ruby carries is not in this file.
        It is in the runtime, and in every app built with it, in

        #{lacking.map { |folder| "  #{folder}/" }.join("\n")}

        and Outfit publishes it in

          #{@outfit.sources_url}
      REST
    end
  end
end
