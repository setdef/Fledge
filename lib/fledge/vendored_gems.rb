# frozen_string_literal: true

require_relative "error"
require_relative "vendored_gems/origin"
require_relative "vendored_gems/record"

module Fledge
  # The gems of an app whose extensions were compiled earlier, from a source
  # that has them: a project's Folder of <tt>vendor/fledge/PLATFORM</tt>.
  #
  # Only a Mac compiles a gem's extension for macOS or iOS, though the gem
  # seldom changes. So <tt>fledge vendor</tt> and <tt>fledge ios
  # vendor</tt> keep what a Mac compiled in the project, and a build on any
  # system uses it in place of a compiler. A build uses a compiled gem only
  # for what it was compiled from and for (Origin), and this class says why
  # it passed over any other.
  #
  # Use it through VendoredGems::Desktop or VendoredGems::Phone, which turn
  # a Record into what each kind of build makes of a gem.
  class VendoredGems # :nodoc:
    # The compiled gems that +source+ has, a Folder or what answers as one
    # does, for +platform+, whose runtime has +ruby+ (Origin::Ruby).
    def initialize(source:, platform:, ruby:)
      @source = source
      @platform = platform
      @ruby = ruby
      @origins = {} # : Hash[locked_gem, Origin]
      @records = {} # : Hash[locked_gem, Record?]
      @reasons = {} # : Hash[locked_gem, String]
    end

    # The Record of each of +packages+ (by gem) that has an extension and a
    # compiled gem in the source that does for it. +build_args+ holds each
    # gem's build options by its name, and +only+ the gems to look for
    # (default: every one).
    def records(packages, build_args:, only: packages.keys)
      wanted = packages.select { |gem, package| package.extensions? && only.include?(gem) }.keys
      wanted.each do |gem|
        @origins[gem] ||= Origin.of(gem, packages, args: build_args.fetch(gem.name, []), platform: @platform, ruby: @ruby)
        @records[gem] = read(gem) unless @records.key?(gem)
      end
      @records.slice(*wanted).compact
    end

    # Every gem #records was asked about that has an extension.
    def asked
      @origins.keys
    end

    # The gems that have a Record.
    def kept
      @records.compact.keys
    end

    # Why nothing in the source does for +gem+, as a sentence with no period,
    # or +nil+ for a gem #records gave one or was not asked about.
    def reason(gem)
      @reasons[gem]
    end

    # Passes over what the source has of +gem+ after all, for the reason
    # +why+, the end of a sentence about it.
    def refuse(gem, why)
      @records[gem] = nil
      @reasons[gem] = "#{@source.name(gem)} #{why}"
    end

    # Writes the Record of +gem+, one #records was asked about, into the
    # Folder +into+: +entries+ and +libraries+ (Record), in which +hidden+, a
    # Fledge::HiddenFolders, finds no folder of this computer's. Raises
    # Fledge::Error when it does.
    def keep(gem, into:, entries:, hidden:, libraries: {})
      into.check
      telling = entries.values.flatten.find { |entry| hidden.held?(entry.content.to_s) || hidden.held?(entry.link.to_s) }
      if telling
        raise Error, "#{gem}'s #{telling.path} loads a file from a folder of this Mac, so it works on no other computer. " \
          "Have the gem's build link a library that the gem carries, or that macOS has."
      end

      record = Record.new(origin: @origins.fetch(gem), libraries:, entries:)
      into.write(gem, record)
      @records[gem] = record
      @reasons.delete(gem)
    end

    # What a build says of the source: which gems came from it, and which of
    # them it passed over, which it compiles.
    def notes
      passed = @reasons.select { |gem, _| @source.has?(gem) }
      [
        ("Using #{kept.join(', ')} from #{@source}, compiled earlier" unless kept.empty?),
        *passed.map { |gem, why| ["#{why}, so this build compiles #{gem}", @source.advice].compact.join(". ") },
      ].compact
    end

    private def read(gem)
      return refuse(gem, "isn't there") && nil unless @source.has?(gem)

      record = @source.read(gem)
      misfit = record.origin.misfit(@origins.fetch(gem)) or return record
      refuse(gem, misfit)
      nil
    rescue Record::Unusable => e
      refuse(gem, e.message)
      nil
    end
  end
end

require_relative "vendored_gems/compiler"
require_relative "vendored_gems/desktop"
require_relative "vendored_gems/folder"
require_relative "vendored_gems/manifests"
require_relative "vendored_gems/phone"
require_relative "vendored_gems/phone_extensions"
