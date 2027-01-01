# frozen_string_literal: true

require "fileutils"
require "securerandom"
require "tmpdir"
require_relative "../app_around"
require_relative "../app_gems"
require_relative "../bundle"
require_relative "../carried_versions"
require_relative "../chosen_ruby"
require_relative "../error"
require_relative "../gem_fetcher"
require_relative "../git_checkout"
require_relative "../hidden_folders"
require_relative "../long_path"
require_relative "../mobile_extensions"
require_relative "../native_build"
require_relative "../native_build/cross_ruby"
require_relative "../native_build/linux_tools"
require_relative "../native_build/windows_tools"
require_relative "../platform"
require_relative "../runtime_contents"
require_relative "../runtimes"
require_relative "../vendored_gems"
require_relative "../visual_c_runtime"
require_relative "settings"

module Fledge
  class CLI
    # What the commands that make an app's gems ready for a platform share:
    # this computer, the settings the environment gives, and with them the
    # runtimes, the work folder, the gems, and the compilers of one app.
    class Workshop # :nodoc:
      # The settings of the environment.
      attr_reader :settings

      # Takes what Fledge::CLI::Build.new takes of the same names.
      def initialize(err:, env:, host:, ruby:, sums:, gemspec_loads:, around: AppAround::None.new)
        @err = err
        @env = env
        @settings = Settings.new(env)
        @host = host
        @ruby = ruby
        @sums = sums
        @gemspec_loads = gemspec_loads
        @around = around
        @bundle = nil # : Bundle?
      end

      # The Fledge::Platform of this computer. Raises Fledge::Error for one
      # Fledge has no runtime for.
      def computer
        @computer ||= Platform.local(@host)
      end

      # The finder of runtimes, as the settings have it.
      def runtimes(**)
        Runtimes.new(folder: settings["runtime.dir"], unchecked: settings.on?("runtime.unchecked"), mirror: settings["runtime.mirror"],
          cache_home: settings["cache.home"], log: @err, sums: @sums, env: @env, **)
      end

      # The finder of the runtimes that +app+ is built on: the opt-in ones
      # when its project opted in, and on the rubies of the release its
      # project chose, if it chose one.
      def runtimes_for(app)
        config = app.config
        runtimes(opt_in: config.opt_in_components?, chosen: config.ruby&.then { |choice| ChosenRuby.new(choice) })
      end

      # Says, for a build for +platform+ on +runtimes+ that takes another
      # ruby than its kit was tested with, which it is, since the developer takes
      # on what Fledge's CI does for the tested one.
      def say_ruby(runtimes, platform)
        choice = runtimes.choice(platform) or return
        @err.puts "Building on #{choice}, Ruby #{runtimes.ruby(platform).name[ChosenRuby::ARCHIVE, :version]}, as #{Config::FILE} says. #{ChosenRuby::UNTESTED}"
      end

      # The bundle of +app+, which has a Gemfile, read once.
      def bundle(app)
        @bundle ||= Bundle.new(app, gemspec_loads: @gemspec_loads)
      end

      # The RuntimeContents of +platform+'s runtime at +runtime+, with its
      # Ruby below the folder +under+, when its Ruby has the minor
      # version of the Ruby running the build. Fledge has no default Ruby:
      # an app runs on the Ruby its developer runs it with, as Briefcase
      # and PyInstaller package the Python that runs them, at the patch
      # level of Fledge's runtime. Raises Fledge::Error otherwise.
      def contents(runtime, platform, under: "")
        contents = RuntimeContents.read(runtime, under:)
        return contents if minor(contents.ruby_version) == minor(@ruby)

        raise Error, "You are running Ruby #{@ruby}, and Fledge #{VERSION}'s runtime for #{platform} is Ruby #{contents.ruby_version}.\n" \
          "An app runs on the Ruby you build it with: run fledge build with Ruby #{minor(contents.ruby_version)}, " \
          "or use a Fledge release that has a runtime for Ruby #{minor(@ruby)}."
      end

      # Yields, and, when the block fails over some of +gems+ (the app's
      # AppGems, or +nil+), says first which of them the runtime whose
      # RuntimeContents are +contents+ carries at another version than the
      # lockfile's (CarriedVersions).
      def advising(contents, gems)
        yield
      rescue GemError => e
        raise e unless gems

        raise CarriedVersions.new(contents.gems, lockfile: gems.lockfile).advised(e, gems.locked)
      end

      # The gems of +app+, which has a Gemfile: Fledge keeps the gems it
      # downloads beside its runtimes, in <tt>~/.cache/fledge/gems</tt>,
      # and the git repositories it fetches in <tt>~/.cache/fledge/git</tt>.
      # +compiler+ compiles them, +project+ and +disk+ say what of their
      # folders ships, and +kept+ holds those compiled earlier for a phone.
      # Those from git are the ones of the app that Fledge is in, if it has
      # them. +reusing+ is whether +compiler+ is one of #reusing for this
      # computer's platform.
      def gems(app, project:, runtimes:, work:, compiler:, disk:, kept: VendoredGems::Phone::None.new, reusing: false)
        fetcher = GemFetcher.new(cache: File.join(File.dirname(runtimes.cache), "gems"), project: app.root, log: @err, env: @env, around: @around)
        AppGems.new(app:, bundle: bundle(app), fetcher:, checkouts: checkouts(git(runtimes, work), disk, reusing:), compiler:,
          system32: VisualCRuntime.system32(@env), project:, disk:, kept:, around: @around)
      end

      # What compiles the gems of +app+ for +platform+ (default: this
      # computer's).
      def compiler(app, runtimes, work, platform: computer)
        return cross_compiler(app, platform, runtimes, work) if platform != computer && platform.os != "darwin"

        NativeBuild.new(platform:, runtimes:, work:, log: @err, env: @env, computer:,
          hidden: (computer.os == "darwin") ? hidden(app, work) : HiddenFolders.new([]))
      end

      # +native+ (#compiler), or what uses the gems that were compiled for the
      # app that Fledge is in before it has +native+ compile the rest, for the
      # runtime whose RuntimeContents are +contents+.
      def reusing(native, runtimes, contents, work)
        platform = native.platform
        @around.compiler(native, ruby: ruby(platform, runtimes, contents), floor: runtimes.linux_floor(platform), git: git(runtimes, work), log: @err)
      end

      # The compiled gems that +source+ (VendoredGems::Folder) has for
      # +platform+, for the Ruby of the runtime that +runtimes+ gives and whose
      # RuntimeContents are +contents+.
      def vendored(source, platform, runtimes, contents)
        VendoredGems.new(source:, platform:, ruby: ruby(platform, runtimes, contents))
      end

      # The Ruby that gems for +platform+ compile for: that of the runtime that
      # +runtimes+ gives and whose RuntimeContents are +contents+.
      def ruby(platform, runtimes, contents)
        VendoredGems::Origin::Ruby.new(version: contents.ruby_version, archive: runtimes.ruby(platform).sha256)
      end

      # What gives +phone+'s project the extensions of +gems+, the gems of
      # +app+, against the runtime whose RuntimeContents are +contents+, or
      # +nil+ for an app with none: for iOS, those that +kept+ holds, and
      # the rest compiled.
      def extensions(app, gems, phone, runtimes, work, contents, names, kept: VendoredGems::Phone::None.new)
        all = gems.extension_packages
        return nil if all.empty?

        build_args = gems.extension_build_args
        ios = phone.name == "ios"
        compiling = lambda do |packages|
          runtimes.check_computer(computer, phone)
          MobileExtensions.new(platform: phone, packages:, build_args:, host: computer, runtimes:,
            work: File.join(work, "mobile-extensions"), log: @err, gem_dir: contents.gem_dir, env: @env,
            dependencies: gems.extension_dependencies, names:, hidden: (hidden(app, work) if ios), **settings.android)
        end
        ios ? VendoredGems::PhoneExtensions.new(all, kept:, build_args:, work:, &compiling) : compiling.call(all)
      end

      # Makes the build's work folder, where gems compile, in the
      # computer's temporary folder, yields it, and removes it. Its path
      # names each folder by its long name (Fledge::LongPath), whatever
      # +TMP+ says: a gem's build may escape it for a POSIX shell and run
      # that through cmd.exe, as mini_portile2 does, where an 8.3 name's
      # escaped tilde names no file.
      #
      # It is as long each time, as Dir.mktmpdir's isn't, since
      # Fledge::HiddenFolders writes over it in a compiled file at its
      # length, and a gem compiled twice has the same bytes.
      def folder
        folder = File.join(LongPath.of(Dir.tmpdir), "fledge-build-#{SecureRandom.hex(8)}")
        Dir.mkdir(folder, 0o700)
        begin
          yield folder
        ensure
          FileUtils.rm_rf(folder)
        end
      end

      # Yields a build's work folder and, for a phone's build, the names
      # with no space in them its compilers take
      # (MobileExtensions::SpacelessNames), and removes both.
      def folders
        folder do |work|
          MobileExtensions::SpacelessNames.open(host: computer) { |names| yield work, names }
        end
      end

      # What fetches the repositories of gems.
      private def git(runtimes, work)
        @git ||= GitCheckout.new(cache: File.join(File.dirname(runtimes.cache), "git"), work:, log: @err)
      end

      # The checkouts of the app that Fledge is in, and those of +git+. A disk
      # that keeps no link and no mode, such as Windows' in a build for Linux,
      # has them from git alone.
      private def checkouts(git, disk, reusing:)
        disk.keeps_links? ? AppAround::Checkouts.new(@around, git, compiled: reusing && @around.compiled_for?(computer)) : git
      end

      # What compiles the gems of +app+ for +platform+, which is another one
      # than this computer's.
      private def cross_compiler(app, platform, runtimes, work)
        folder = File.join(work, "cross-#{platform}")
        tools = (platform.windows? ? NativeBuild::WindowsTools : NativeBuild::LinuxTools).new(platform:, computer:, runtimes:, work: folder, log: @err)
        ruby = NativeBuild::CrossRuby.new(target: platform, computer:, tools:, runtimes:, work: folder, log: @err, env: @env,
          logs: File.join(File.dirname(runtimes.cache), "logs"))
        NativeBuild.new(platform:, runtimes:, work:, log: @err, env: @env, hidden: hidden(app, work).with(runtimes.cache), ruby:, computer:)
      end

      # This computer's folders, which no file it compiles for +app+ in
      # +work+ may tell of.
      def hidden(app, work)
        HiddenFolders.of(app.root, work, env: @env)
      end

      # The major and minor version of the Ruby version +version+.
      private def minor(version)
        version.split(".").first(2).join(".")
      end
    end
  end
end
