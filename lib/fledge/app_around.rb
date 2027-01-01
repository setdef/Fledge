# frozen_string_literal: true

require "bundler"
require_relative "app"
require_relative "assembly"
require_relative "bundle"
require_relative "error"
require_relative "evaluation"
require_relative "git_package"
require_relative "shipped_libraries"
require_relative "vendored_gems"

module Fledge
  # The app that this Fledge is in, when an app built with +build-tools+ runs
  # the Fledge in its tools folder.
  #
  # Such an app has what a build would otherwise compile, fetch, or look for on
  # the computer: compiled gems, gems from git, and the libraries and DLLs of
  # other companies that its project chose to ship. The person who builds with
  # it may have no compiler, git, or network, so a build takes what the app has
  # before it looks anywhere else. This class answers what the app has, and
  # every check of a build judges it as it judges what comes from elsewhere.
  #
  # Fledge finds the app by its folder (::find), by the launcher's rule: a
  # Fledge in <tt>tools/fledge</tt> of a folder with a <tt>fledge.cfg</tt>.
  class AppAround # :nodoc:
    # For a Fledge that is in no app.
    class None # :nodoc:
      # +native+, which compiles every gem.
      def compiler(native, **)
        native
      end

      # Whether it has gems that were compiled for +platform+: no.
      def compiled_for?(_platform)
        false
      end

      # The folder of a checkout of +gem+: none.
      def checkout(_gem, compiled: true)
        nil
      end

      # The folder of the libraries it ships: none.
      def gem_file(_gem)
        nil
      end

      def libraries
        nil
      end

      # The folder of the DLLs it ships: none.
      def dlls
        nil
      end
    end

    # The path of Fledge's folder in an app, which has the app's.
    PLACE = %r{\A(?<app>.+)/#{Assembly::TOOLS}/#{Assembly::FledgeTool::NAME}/app/gems/fledge-[^/]+\z}

    # The app around the Fledge in the folder +root+ (default: this one's), or
    # None.
    def self.find(root = File.expand_path("../..", __dir__.to_s))
      folder = File.realpath(root)[PLACE, :app]
      config = File.join(folder.to_s, Assembly::CONFIG)
      return None.new unless folder && File.file?(config)

      new(folder, config: File.read(config, encoding: Encoding::UTF_8))
    end

    # The app whose runtime and project are in +folder+, as +config+, its
    # <tt>fledge.cfg</tt>, says.
    def initialize(folder, config:)
      @folder = folder
      # The name of its main program is what a message calls the app.
      @name = config[/^#{Assembly::MAIN_PROGRAM}(.+)$/, 1].to_s
      @platform = config[Assembly::BUILT_FOR, 1]
      @gemfile = config[/^gemfile = (.+)$/, 1]
    end

    # Whether it has gems that were compiled for +platform+.
    def compiled_for?(platform)
      platform.to_s == @platform
    end

    # What takes the place of +native+, a Fledge::NativeBuild for the Ruby
    # +ruby+ (VendoredGems::Origin::Ruby) and for Linux as old as +floor+
    # (Fledge::LinuxFloor, or +nil+ elsewhere): a Compiler that uses the app's
    # compiled gems, with the repositories of +git+, a Fledge::GitCheckout, or
    # +native+ itself when the app is for another platform.
    def compiler(native, ruby:, floor:, git:, log:)
      platform = native.platform
      return native unless compiled_for?(platform)

      store = VendoredGems.new(source: Gems.new(@folder, @name), platform:, ruby:)
      Compiler.new(self, kept: VendoredGems::Desktop.new(store, platform, floor:, holder: @name), native:, git:, log:)
    end

    # The folder in which it has a checkout of the repository of +gem+ (a
    # Fledge::GitGem) at the locked revision with the gem in it, as Bundler
    # keeps one, or +nil+. Without +compiled+, only for a gem that has nothing
    # to compile: the app has compiled files of any other among the gem's.
    def checkout(gem, compiled: true)
      folder = File.join(@folder, gem_dir, "bundler", "gems", gem.scope)
      _, spec = GitPackage.gemspec(gem, folder) if locks?(gem)
      folder if spec && (compiled || spec.extensions.empty?)
    end

    # The folder of the macOS libraries it ships (Fledge::ShippedLibraries).
    def libraries
      File.join(@folder, ShippedLibraries::FOLDER)
    end

    # The folder of the DLLs it ships (Fledge::VisualCRuntime).
    def dlls
      File.join(@folder, "ruby", "bin")
    end

    # Whether the app was built with the repository of +gem+ at the same
    # revision, with its submodules or without them alike.
    def gem_file(gem)
      path = File.join(@folder, gem_dir, "cache", gem.file_name)
      path if published[gem.lock_name] == gem.sha256 && File.file?(path)
    end

    def to_s
      @name
    end

    private def published
      @published ||= File.file?(lockfile) ? Bundle.checksums(File.read(lockfile, encoding: Encoding::UTF_8)) : {} # : Hash[String, String]
    end

    private def lockfile
      name = @gemfile.to_s
      File.join(@folder, "app", App::LOCKFILES.fetch(name, "#{name}.lock"))
    end

    private def locks?(gem)
      locked.any? { |source| source.options["revision"] == gem.revision && (source.submodules ? true : false) == gem.submodules }
    end

    # The git repositories in the app's lockfile.
    private def locked
      @locked ||= File.file?(lockfile) ? sources(File.join(@folder, "app", @gemfile.to_s), lockfile).grep(Bundler::Source::Git) : [] # : Array[Bundler::Source::Git]
    end

    private def sources(gemfile, lockfile)
      Evaluation.at_project(gemfile) { Bundler::LockfileParser.new(File.read(lockfile)).sources }
    end

    private def gem_dir
      Dir.glob("{,ruby/}lib/ruby/gems/*", base: @folder).first.to_s
    end
  end
end

require_relative "app_around/checkouts"
require_relative "app_around/compiler"
require_relative "app_around/gems"
