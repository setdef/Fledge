# frozen_string_literal: true

require "fileutils"
require_relative "archive"
require_relative "entry"
require_relative "error"
require_relative "ignored_files"
require_relative "vendored_gems/origin"
require_relative "vendored_gems/record"

module Fledge
  # The compiled gems a project keeps for one platform, a file for each in
  # <tt>vendor/fledge/PLATFORM</tt>.
  #
  # Only a Mac compiles a gem's extension for macOS or iOS, though the gem
  # seldom changes. So <tt>fledge vendor</tt> and <tt>fledge ios
  # vendor</tt> keep what a Mac compiled in the project, and a build on any
  # system uses it in place of a compiler. A build uses a file only for
  # what it was compiled from and for (Origin), and this class says why it
  # passed over any other.
  #
  # Use it through VendoredGems::Desktop or VendoredGems::Phone, which turn
  # a file's Record into what each kind of build makes of a gem.
  class VendoredGems # :nodoc:
    # The project's folder of compiled gems.
    FOLDER = "vendor/fledge"

    # The compiled gems for +platform+ in the project at +root+, whose
    # runtime has +ruby+ (Origin::Ruby).
    def initialize(root:, platform:, ruby:)
      @root = root
      @platform = platform
      @ruby = ruby
      @origins = {} # : Hash[locked_gem, Origin]
      @records = {} # : Hash[locked_gem, Record?]
      @reasons = {} # : Hash[locked_gem, String]
    end

    # The folder of the files, relative to the project.
    def folder
      "#{FOLDER}/#{@platform}"
    end

    # The Record of each of +packages+ (by gem) that has an extension and a
    # file that does for it. +build_args+ holds each gem's build options by
    # its name.
    def records(packages, build_args:)
      wanted = packages.select { |_, package| package.extensions? }.keys
      wanted.each do |gem|
        @origins[gem] ||= Origin.of(gem, packages, args: build_args.fetch(gem.name, []), platform: @platform, ruby: @ruby)
        @records[gem] = read(gem) unless @records.key?(gem)
      end
      @records.slice(*wanted).compact
    end

    # Why no file does for +gem+, as a sentence with no period, or +nil+ for
    # a gem #records gave one or was not asked about.
    def reason(gem)
      @reasons[gem]
    end

    # Whether a file for +gem+ is there, whatever it holds.
    def file?(gem)
      File.file?(File.join(@root, path(gem)))
    end

    # Passes over the file of +gem+ after all, for the reason +why+, the end
    # of a sentence about the file.
    def refuse(gem, why)
      @records[gem] = nil
      @reasons[gem] = "#{path(gem)} #{why}"
    end

    # Writes the file of +gem+, one #records was asked about: +entries+ and
    # +libraries+ (Record), in which +hidden+, a Fledge::HiddenFolders, finds
    # no folder of this computer's. Raises Fledge::Error when it does.
    def keep(gem, entries:, hidden:, libraries: {})
      check_folder
      telling = entries.values.flatten.find { |entry| hidden.held?(entry.content.to_s) || hidden.held?(entry.link.to_s) }
      if telling
        raise Error, "#{gem}'s #{telling.path} loads a file from a folder of this Mac, so it works on no other computer. " \
          "Have the gem's build link a library that the gem carries, or that macOS has."
      end

      record = Record.new(origin: @origins.fetch(gem), libraries:, entries:)
      file = File.join(@root, path(gem))
      FileUtils.mkdir_p(File.dirname(file))
      record.write(file)
      @records[gem] = record
      @reasons.delete(gem)
    end

    # The absolute path of the file of each gem that has a Record, in order.
    def files
      @records.compact.keys.map { |gem| File.join(@root, path(gem)) }.sort
    end

    # What a build says of the files: which gems came from them, and which
    # files it passed over, whose gems it compiles.
    def notes
      kept = @records.compact.keys
      passed = @reasons.select { |gem, _| file?(gem) }
      command = (@platform.to_s == "ios") ? "fledge ios vendor" : "fledge vendor"
      [
        ("Using #{kept.join(', ')} from #{folder}, compiled earlier" unless kept.empty?),
        *passed.map { |gem, why| "#{why}, so this build compiles #{gem}. Run #{command} to compile it once for every build" },
      ].compact
    end

    # The files in the folder, relative to the project, that are for none of
    # the gems #records was asked about.
    def unused
      Dir.glob("#{folder}/*#{Archive::TAR_GZ}", base: @root).sort - @origins.keys.map { |gem| path(gem) }
    end

    # What of the files git ignores, relative to the project, or +nil+.
    def ignored
      return if files.empty?

      ignored = IgnoredFiles.new(@root)
      files.filter_map { |file| ignored.holder(file.delete_prefix("#{@root}/")) }.first
    end

    # Raises Fledge::Error when a link is on the way to the files, which would
    # have them written and deleted in another folder.
    def check_folder
      link = Entry.link_at(@root, folder) or return
      raise Error, "#{link} is a symbolic link, and fledge writes and deletes compiled gems only in the project's own folders. " \
        "Put a folder in its place, then run it again."
    end

    # Deletes the files of #unused, and returns their paths.
    def prune
      check_folder
      unused.each { |file| File.delete(File.join(@root, file)) }
    end

    private def read(gem)
      return refuse(gem, "isn't there") && nil unless file?(gem)

      record = Record.read(File.join(@root, path(gem)))
      misfit = record.origin.misfit(@origins.fetch(gem)) or return record
      refuse(gem, misfit)
      nil
    rescue Record::Unusable => e
      refuse(gem, e.message)
      nil
    end

    private def path(gem)
      "#{folder}/#{gem.name}-#{gem.version}#{Archive::TAR_GZ}"
    end
  end
end

require_relative "vendored_gems/compiler"
require_relative "vendored_gems/desktop"
require_relative "vendored_gems/phone"
require_relative "vendored_gems/phone_extensions"
