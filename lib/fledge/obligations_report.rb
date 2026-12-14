# frozen_string_literal: true

require_relative "config"

module Fledge
  # What a build says of the project's
  # <tt>accept-additional-license-obligations</tt> node (Config), read
  # back to the developer who wrote it: for each choice, what the app or
  # its installers contain because of it, with its license where Fledge
  # knows it, and otherwise that the license is the developer's to check.
  #
  # It is one block, printed on standard error after the gems compile and
  # before the paths of what the build wrote, and none when the project
  # chose nothing.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   report = Fledge::ObligationsReport.new(config:, platform:, holder: contents, libraries: { "libSDL3.0.dylib" => "/opt/homebrew/lib/libSDL3.0.dylib" })
  #   report.lines
  #   # => ["fledge.kdl's accept-additional-license-obligations puts this in the app or its installers:",
  #   #     "  opt-in-components: ...",
  #   #     "  libraries: libSDL3.0.dylib from /opt/homebrew/lib/libSDL3.0.dylib; its license is yours to check"]
  #--
  # SPDX-SnippetEnd
  #++
  class ObligationsReport
    # [config] The project's Fledge::Config.
    # [platform] The Fledge::Platform or Fledge::MobilePlatform built for.
    # [holder] What holds the runtime's bill of materials: its
    #          Fledge::RuntimeContents or a Fledge::BuiltApp, which is
    #          asked for it only when the project chose
    #          +opt-in-components+ on a platform that has an opt-in
    #          runtime, or +nil+.
    # [libraries] Where on this computer each library the app ships came
    #             from, by its file name.
    # [dlls] The same for Microsoft's Visual C++ DLLs.
    def initialize(config:, platform:, holder: nil, libraries: {}, dlls: {})
      @config = config
      @platform = platform
      @holder = holder
      @libraries = libraries
      @dlls = dlls
    end

    # The lines to print, none when the project chose nothing.
    def lines
      choices = [*opt_in, *copied("libraries", @libraries), *copied("visual-c-runtime", @dlls)]
      return [] if choices.empty?

      ["fledge.kdl's #{Config::AdditionalLicenseObligations::NODE} puts this in the app or its installers:", *choices.map { |line| "  #{line}" }]
    end

    private def opt_in
      return [] unless @config.opt_in_components?
      return ["opt-in-components: nothing, since #{@platform} has no opt-in runtime and the app is on its default runtime"] unless @platform.opt_in_runtime?

      holder = @holder or return []
      components = Config::Node.sentence(holder.sbom.opt_in_only.map(&:to_s))
      ["opt-in-components: #{@platform}'s opt-in runtime, with #{components}, whose licenses and sources are in the app's notices folder"]
    end

    private def copied(choice, sources)
      return [] if sources.empty?

      from = sources.map { |name, source| "#{name} from #{source}" }
      whose = sources.one? ? "its license is" : "their licenses are"
      ["#{choice}: #{Config::Node.sentence(from)}; #{whose} yours to check"]
    end
  end
end
