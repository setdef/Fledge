# frozen_string_literal: true

require_relative "../../lib/fledge/mobile_platform"
require_relative "../../lib/fledge/oldest_system"

class PinCheck
  # What a person changes to have Fledge's apps support no older system than
  # a ruby of Outfit's needs (Fledge::OldestSystem): the constant that says
  # which is the oldest, and what else changes with it.
  module OldestSystem
    RAISED = {
      "glibc" => ["Fledge::Platform::LINUX_FLOORS", ", with its image in runtime/sources.yml's manylinux pin"],
      "musl" => ["Fledge::Platform::MUSL_MINIMUM", ", with a list of that musl's symbols in lib/fledge/ and every other place that gives it"],
      "macOS" => ["Fledge::Platform::MACOS_MINIMUM", ""],
      "iOS" => ["Fledge::OldestSystem::IOS", ", with every other place that gives it"],
      "Android API" => ["Fledge::OldestSystem::ANDROID_API", ", with every other place that gives it"],
    }.freeze

    # The oldest system of the +kind+ of runtime (default, optin) of the
    # platform named +platform+ (Fledge::OldestSystem.of).
    def self.of(platform, kind)
      Fledge::OldestSystem.of(Fledge::MobilePlatform.find(platform) || Fledge::Platform.find(platform), opt_in: kind == "optin")
    end

    # What keeps the ruby unpacked in +folder+ out of +platform+'s +kind+ of
    # runtime, as the end of a sentence about it, or nil.
    def self.problem(folder, platform, kind)
      oldest = of(platform, kind) or return
      constant, besides = RAISED.fetch(oldest.system)
      oldest.problem(folder, "#{platform}'s #{kind} runtime",
        advice: ". Raising #{constant} is a breaking change, which a person makes#{besides}, before this move")
    end
  end
end
