# frozen_string_literal: true

require_relative "default_contents"
require_relative "download"
require_relative "error"
require_relative "oldest_system"
require_relative "ruby_choice"
require_relative "runtime_join/ruby"
require_relative "sbom"
require_relative "version"

module Fledge
  # The rubies of the release that a project chose, for Fledge::Runtimes:
  # which archive of the release's a platform's runtime takes, and whether
  # an app may be built on it.
  #
  # Fledge's CI tests a kit with one ruby. What it checks of that one before
  # a release is checked here of another, before anything compiles.
  class ChosenRuby # :nodoc:
    # The name of an archive of Outfit's: the Ruby in it, and what it is for,
    # such as x86_64_linux_optin.
    ARCHIVE = /\Aruby-(?<version>(?<line>\d+\.\d+)\.\d+(?:-\w+)?)\.(?<use>\w+)\.tar\.gz\z/

    # The choice, a Fledge::RubyChoice.
    attr_reader :choice

    # +host+ is where the choice's repository is.
    def initialize(choice, host: RubyChoice::HOST)
      @choice = choice
      @host = host
    end

    # The address of the release's files.
    def url
      @choice.url(@host)
    end

    # The release's archive for +platform+, a Fledge::RuntimeJoin::Ruby:
    # the one for the use that +tested+ is for, the archive that Fledge's
    # kit was tested with, or +tested+ itself when the choice is its release.
    # The block gives the SHA-256 of each file of the release, by its name.
    # Raises Fledge::Error when the release doesn't exist, or has no archive
    # that the kit's programs can run.
    def ruby(platform, tested)
      return tested if tested.url == "#{url}/#{tested.name}"

      sums = listed { yield }
      name = named(sums.keys, platform, tested.name)
      RuntimeJoin::Ruby.new(url: "#{url}/#{name}", sha256: sums.fetch(name), pinned_by: "#{@choice}'s SHA256SUMS lists", advice:)
    end

    # Raises Fledge::Error unless apps may be built on +ruby+, whose runtime
    # for +platform+ is laid out in the folder +stage+: it has to run on the
    # oldest system that the apps say they run on, and in a default runtime,
    # hold only what Outfit rules "both".
    def check(ruby, platform, stage, opt_in:)
      system = OldestSystem.of(platform, opt_in:)&.problem(stage, "#{platform}'s #{opt_in ? 'opt-in' : 'default'} runtime")
      ruby.refuse("it #{system}") if system
      return if opt_in

      license = DefaultContents.fault(Sbom.in(stage))
      ruby.with(advice: "#{advice} A newer Fledge may know a ruling that Fledge #{VERSION} doesn't.").refuse("it #{license}") if license
    end

    # What a runtime on +ruby+ is known by: the ruby, and the oldest system
    # it was checked for, since a project can have its Mac app need a newer
    # one than another project's.
    def mark(ruby, platform, opt_in:)
      [ruby.sha256, OldestSystem.of(platform, opt_in:)&.minimum].compact.join(" ")
    end

    # Why a build on +ruby+ is the developer's to test, in one line, or nil
    # when Fledge's CI tested +tested+, which is the same.
    def note(ruby, tested)
      "Building on #{@choice}, Ruby #{version(ruby)}, as fledge.kdl says. Fledge #{VERSION}'s CI didn't test it with this ruby." unless ruby == tested
    end

    private def version(ruby)
      ruby.name[ARCHIVE, :version].to_s
    end

    private def listed
      yield
    rescue Download::Missing => e
      raise Error, "fledge.kdl chooses #{@choice}, which is no release of Outfit's: #{e.message}. " \
        "Write the number of one that #{@choice.releases} lists, as in #{@choice.with(release: '1.0.2').node}."
    end

    # The name, among +names+, of the newest archive for the use that the
    # one named +tested+ is for, and of its line of Ruby.
    private def named(names, platform, tested)
      line = tested[ARCHIVE, :line]
      archives = names.filter_map { |name| ARCHIVE.match(name) }.select { |archive| archive[:use] == tested[ARCHIVE, :use] }
      raise Error, "#{@choice}, which fledge.kdl chooses, has no ruby for #{platform}. #{advice}" if archives.empty?

      fitting = archives.select { |archive| archive[:line] == line }
      return fitting.max_by { |archive| Gem::Version.new(archive[:version].to_s) }.to_s unless fitting.empty?

      raise Error, "#{@choice}, which fledge.kdl chooses, is Ruby #{archives.map { |archive| archive[:version] }.join(' and ')}, and Fledge #{VERSION} " \
        "builds apps on Ruby #{line} alone. Choose a release that is Ruby #{line}, or use a Fledge whose apps run on that Ruby."
    end

    private def advice
      "Choose another release in fledge.kdl, from #{@choice.releases}, or take the ruby node out to build on the ruby that Fledge #{VERSION} was tested with."
    end
  end
end
