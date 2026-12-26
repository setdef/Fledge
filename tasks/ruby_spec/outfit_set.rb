# frozen_string_literal: true

require "yaml"
require_relative "pinned"
require_relative "specs"

class RubySpec
  # Outfit's set for the phones and for musl Linux: the examples of
  # ruby/spec that may fail in an app on each. Outfit sets it for each
  # release, in its builder (outfit-rb/build-tools).
  # Beside them, only Phone::JUSTIFIED_FAILURES may fail: any other
  # example that fails in an app is a defect of Fledge's, or of the ruby.
  #
  # The builder's archive at the commit that made the release is a pin
  # (outfit-build-tools in runtime/sources.yml), which the pin watch moves
  # with the release. The builder keeps the set as YAML, apart from its
  # code, so that other programs than its check can read it (its
  # docs/contributors/design/rubies.md). OutfitSet#may_fail reads that
  # file as data: none of the builder's code runs, and, since the builder
  # is under the AGPL, none of its files is copied here.
  #
  # The set holds the lists of one release, at one commit of the builder:
  # +revision+ is that commit, and +url+ and +sha256+ are its archive's.
  class OutfitSet < Data.define(:url, :sha256, :revision)
    include Pinned

    # The set's file in the builder's folder.
    FILE = File.join("tasks", "ruby_spec", "exceptions.yml")

    # The file's name for each platform it lists examples for that Fledge
    # excuses: the phones and musl Linux, where a phone's system or musl's C
    # library can't run an example.
    NAMES = { "ios" => "ios", "android" => "android", "x86_64-linux-musl" => "linux-musl", "aarch64-linux-musl" => "linux-musl" }.freeze

    # The set of the pin +sources+ (runtime/sources.yml) holds.
    def self.for(sources: YAML.safe_load_file(Specs::SOURCES))
      pin = sources.fetch("outfit-build-tools")
      new(url: pin.fetch("url"), sha256: pin.fetch("sha256"), revision: pin.fetch("revision"))
    end

    # The names of the examples that may fail ("core: Array#first
    # returns..."), by each of NAMES' platforms, read from the archive
    # unpacked at +folder+. Raises, saying why and what to change, when the
    # file isn't as this reads it, or when no group of it is of a platform,
    # since such a set was not read. A list may be empty.
    def may_fail(folder)
      groups = groups(YAML.safe_load_file(File.join(folder, FILE), symbolize_names: true))
      NAMES.to_h do |platform, name|
        of_platform = groups.select { |platforms, _| platforms.include?(name) }
        raise unreadable("no group is of #{name}, its name for #{platform}") if of_platform.empty?

        [platform, of_platform.flat_map(&:last)]
      end
    rescue SystemCallError, Psych::Exception, NoMatchingPatternError => e
      raise unreadable("#{e.class}: #{e.message.slice(0, 500)}")
    end

    # Each group of exceptions in +reasons+, as its platforms and the names
    # of its examples. A group also lists the methods a ruby lacks, which
    # are no examples. A key this doesn't know could narrow which rubies or
    # runs a group is of, so it is refused rather than passed over.
    private def groups(reasons)
      reasons => [*]
      reasons.flat_map do |reason|
        reason => { exceptions: [*] => groups }
        groups.map do |group|
          group => { platforms: [*] => platforms, **kinds }
          unknown = kinds.keys - %i[examples methods]
          raise unreadable("a group has #{unknown.join(' and ')}, which may change what it excuses") unless unknown.empty?

          kinds.fetch(:examples, {}) => Hash => examples
          [platforms, examples.keys.map(&:to_s)]
        end
      end
    end

    private def unreadable(why)
      RuntimeError.new(<<~MESSAGE)
        Outfit's set at build-tools #{revision} can't be read from #{FILE}: #{why}
        Read how that commit of outfit-rb/build-tools keeps the set, and change RubySpec::OutfitSet (tasks/ruby_spec/outfit_set.rb) to read it.
      MESSAGE
    end
  end
end
