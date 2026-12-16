# frozen_string_literal: true

require "json"
require "open3"
require "rbconfig"
require "tmpdir"
require "yaml"
require_relative "pinned"
require_relative "specs"

class RubySpec
  # Outfit's set for the phones: the examples of ruby/spec that may fail
  # in an app on each phone, and what its run never runs there. Outfit
  # sets both for each release, in its builder (outfit-rb/build-tools).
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

    # The phones the set has lists for.
    PHONES = %w[ios android].freeze

    # The program that prints the lists of the archive in its one argument.
    READER = File.join(__dir__, "outfit_set_reader.rb")

    # What one phone's run does with ruby/spec: +failing+, the names of
    # the examples that may fail ("core: Array#first returns..."), +files+,
    # spec files and folders relative to ruby/spec's folder that never
    # run, and +examples+, descriptions, each of which leaves out the
    # examples whose descriptions hold it.
    Lists = Data.define(:failing, :files, :examples)

    # The set of the pin +sources+ (runtime/sources.yml) holds.
    def self.for(sources: YAML.safe_load_file(Specs::SOURCES))
      pin = sources.fetch("outfit-build-tools")
      new(url: pin.fetch("url"), sha256: pin.fetch("sha256"), revision: pin.fetch("revision"))
    end

    # Each phone's Lists, read from the archive unpacked at +folder+ by
    # +ruby+ in a separate process, with none of this process's Bundler
    # setup. Raises, saying why, when the reader fails, or when a phone has
    # no examples that may fail, or leaves nothing out, since a set that
    # says neither is one that was not read.
    def lists(folder, ruby: RbConfig.ruby)
      output, error, status = Open3.capture3({ "RUBYOPT" => nil, "RUBYLIB" => nil, "BUNDLE_GEMFILE" => nil }, ruby, READER, folder, chdir: Dir.tmpdir)
      raise "reading Outfit's set at build-tools #{revision} failed:\n#{error}" unless status.success?

      read = JSON.parse(output)
      PHONES.to_h { |phone| [phone, lists_of(phone, read)] }
    end

    private def lists_of(phone, read)
      failing = read.dig("failing", phone).to_a
      left_out = read.dig("left_out", phone) || {}
      lists = Lists.new(failing:, files: left_out.fetch("files", []), examples: left_out.fetch("examples", []))
      raise "Outfit's set at build-tools #{revision} has no examples that may fail on #{phone}" if failing.empty?
      raise "Outfit's set at build-tools #{revision} leaves nothing out on #{phone}" if lists.files.empty? && lists.examples.empty?

      lists
    end
  end
end
