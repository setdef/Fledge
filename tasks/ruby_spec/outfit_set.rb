# frozen_string_literal: true

require "json"
require "open3"
require "rbconfig"
require "tmpdir"
require "yaml"
require_relative "pinned"
require_relative "specs"

class RubySpec
  # Outfit's set for the phones and for musl Linux: the examples of
  # ruby/spec that may fail in an app on each, and what a phone's run
  # never runs. Outfit sets both for each release, in its builder
  # (outfit-rb/build-tools), and sets nothing to leave out on musl Linux.
  # Beside them, only Phone::JUSTIFIED_FAILURES may fail: any other
  # example that fails in an app is a defect of Fledge's, or of the ruby.
  #
  # The builder's archive at the commit that made the release is a pin
  # (outfit-build-tools in runtime/sources.yml), which the pin watch moves
  # with the release. Its code is under the AGPL, so none of it is copied
  # here and none of it loads into this process: OutfitSet#lists runs
  # outfit_set_reader.rb on the archive's files in a separate Ruby process,
  # which loads the builder's task file, as the builder does, and prints
  # the two lists as JSON.
  #
  # The set holds the lists of one release, at one commit of the builder:
  # +revision+ is that commit, and +url+ and +sha256+ are its archive's.
  class OutfitSet < Data.define(:url, :sha256, :revision)
    include Pinned

    # The phones the set has lists of examples that may fail and of what
    # never runs for.
    PHONES = %w[ios android].freeze

    # The desktops the set has lists of examples that may fail for, and
    # none of what never runs: musl Linux, where musl's C library can't
    # run an example, as a phone's system can't run some.
    DESKTOPS = %w[x86_64-linux-musl aarch64-linux-musl].freeze

    # The program that prints the lists of the archive in its one argument.
    READER = File.join(__dir__, "outfit_set_reader.rb")

    # What one platform's run does with ruby/spec: +failing+, the names of
    # the examples that may fail ("core: Array#first returns..."), +files+,
    # spec files and folders relative to ruby/spec's folder that never
    # run, and +examples+, the whole descriptions of the examples that
    # never run.
    Lists = Data.define(:failing, :files, :examples)

    # The set of the pin +sources+ (runtime/sources.yml) holds.
    def self.for(sources: YAML.safe_load_file(Specs::SOURCES))
      pin = sources.fetch("outfit-build-tools")
      new(url: pin.fetch("url"), sha256: pin.fetch("sha256"), revision: pin.fetch("revision"))
    end

    # Each platform's Lists, by its name in Outfit's set, read from the
    # archive unpacked at +folder+ by +ruby+ in a separate process, with
    # none of this process's Bundler setup. Raises, saying why, when the
    # reader fails, or when the set has no list of the examples that may
    # fail for a platform, or of what a phone leaves out, since a set
    # without them was not read. A list may be empty, and a set with no
    # lists of what is left out, for any phone, leaves nothing out.
    def lists(folder, ruby: RbConfig.ruby)
      output, error, status = Open3.capture3({ "RUBYOPT" => nil, "RUBYLIB" => nil, "BUNDLE_GEMFILE" => nil }, ruby, READER, folder, chdir: Dir.tmpdir)
      raise "reading Outfit's set at build-tools #{revision} failed:\n#{error}" unless status.success?

      read = JSON.parse(output)
      [*PHONES, *DESKTOPS].to_h { |platform| [platform, lists_of(platform, read)] }
    end

    private def lists_of(platform, read)
      failing = read.fetch("failing").fetch(platform) { raise "Outfit's set at build-tools #{revision} has no list of examples that may fail on #{platform}" }
      return Lists.new(failing:, files: [], examples: []) if DESKTOPS.include?(platform) || read["left_out"].nil?

      left_out = read.fetch("left_out").fetch(platform) { raise "Outfit's set at build-tools #{revision} has no list of what is left out on #{platform}" }
      Lists.new(failing:, files: left_out.fetch("files"), examples: left_out.fetch("examples"))
    end
  end
end
