# frozen_string_literal: true

require "digest"
require_relative "config"
require_relative "error"
require_relative "sbom"

module Fledge
  # Whether an app, or a phone's project, of a developer who hasn't chosen
  # +opt-in-components+ holds only what every app may (ADR 111): of what
  # Fledge puts in it, nothing under a license Outfit doesn't rule "both",
  # nothing of an opt-in runtime or an opt-in ruby, and no file of a tool
  # that only makes an app.
  #
  # The license audit holds a default runtime to the same rule as Fledge's
  # CI builds it. This holds each app to it as it is written, from the bill
  # of materials the app itself holds, whichever runtime it came from and
  # whatever put a file in it, so that nothing has to be listed here.
  module DefaultContents # :nodoc:
    # Raises Fledge::Error when +folder+, which holds the notices of an app
    # or a runtime, holds what no app may without the opt-in, unless
    # +opt_in+ says its project opted in.
    def self.check(folder, opt_in:)
      return if opt_in

      sbom = Sbom.in(folder)
      tool = file_of(folder, sbom.tool_files)
      fault = fault(sbom) || (tool && "holds #{tool}, a file of #{Sbom::TOOL_ONLY}") or return
      raise Error, "#{File.basename(folder)} #{fault}, and fledge.kdl doesn't choose #{Config::OptInComponents::NODE}, so no app of this project may hold it. " \
        "This is a fault in Fledge or in its runtime: report it at https://github.com/setdef/Fledge/issues."
    end

    # What keeps the runtime whose bill is +sbom+ from being a default
    # one, as the end of a sentence about it, or nil.
    def self.fault(sbom)
      return "comes from an opt-in runtime" if sbom.opt_in?

      held = sbom.not_for_every_app
      "holds #{Config::Node.sentence(held.map(&:to_s))}, which Outfit doesn't rule \"both\"" unless held.empty?
    end

    private_class_method def self.file_of(folder, sums)
      return if sums.empty?

      paths = Dir.glob("**/*", File::FNM_DOTMATCH, base: folder).select { |path| File.file?(File.join(folder, path)) }
      paths.find { |path| sums.include?(Digest::SHA256.file(File.join(folder, path)).hexdigest) }
    end
  end
end
