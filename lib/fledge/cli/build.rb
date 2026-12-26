# frozen_string_literal: true

require "tmpdir"
require_relative "../app"
require_relative "../app_gems"
require_relative "../archive"
require_relative "../assembly"
require_relative "../built_app"
require_relative "../bundle"
require_relative "../carried_versions"
require_relative "../checksum"
require_relative "../cross_build"
require_relative "../error"
require_relative "../gem_fetcher"
require_relative "../git_checkout"
require_relative "../hidden_folders"
require_relative "../installers"
require_relative "../license_expression"
require_relative "../long_path"
require_relative "../mobile_extensions"
require_relative "../mobile_platform"
require_relative "../mobile_project"
require_relative "../obligations_report"
require_relative "../packages"
require_relative "../native_build"
require_relative "../platform"
require_relative "../project_files"
require_relative "../runtime_contents"
require_relative "../runtimes"
require_relative "../signing"
require_relative "build/options"
require_relative "command_line"
require_relative "settings"

module Fledge
  class CLI
    # The <tt>fledge build</tt> command.
    #
    # Shipping an app means copying it into a runtime for each platform
    # you want it to run on, and archiving each result. Doing
    # that by hand means knowing where each runtime lives, renaming its
    # launcher, and archiving without losing an executable bit.
    #
    # This command builds for the computer it runs on, as Tauri's and
    # Briefcase's builds do, since each platform's app is made with that
    # platform's own tools, or, given a phone, as <tt>fledge ios
    # project</tt> gives it (Fledge::CLI::Phone), writes that phone's project, with
    # Fledge::MobileProject, on a computer whose tools build it. It reads
    # <tt>--out</tt> and the program to ship from its arguments (Fledge::App),
    # finds this platform's runtime through Fledge::Runtimes, adds the gems the
    # app's Gemfile.lock locks for it (Fledge::Bundle and Fledge::AppGems),
    # compiling those that need it (Fledge::NativeBuild) in a work folder
    # it removes afterwards, builds the app with Fledge::Assembly, and
    # prints the path of its archive and of each installer
    # (Fledge::Installers) it wrote, one per line, the archive first,
    # writing beside each its checksum file (Fledge::Checksum), which it
    # does not print. A failed build becomes
    # lines beginning <tt>fledge build:</tt> on the error stream and exit
    # status 1; a mistake in its arguments raises Fledge::UsageError,
    # which Fledge::CLI turns into the usage and exit status 2.
    #
    # Use it through the +fledge+ executable, or through Fledge::CLI.
    #
    # === Examples
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   # From a terminal:
    #   #   $ fledge build my_cool_app/exe/my_cool_app
    #   #   dist/MyCoolApp-x86_64-linux.tar.gz
    #
    #   Fledge::CLI::Build.new(out: $stdout, err: $stderr).call(["examples/hello"]) # => 0
    #--
    # SPDX-SnippetEnd
    #++
    class Build
      # Creates the command.
      #
      # [out] Where results go, such as <tt>$stdout</tt>.
      # [err] Where errors and progress go, such as <tt>$stderr</tt>.
      # [env] The environment Fledge::Runtimes reads (default: +ENV+).
      # [host] The Gem::Platform of the computer it builds for (default:
      #        Gem::Platform.local).
      # [ruby] The version of the Ruby running the build (default:
      #        +RUBY_VERSION+), whose minor version the runtime's Ruby
      #        must have.
      # [sums] The path of a SHA256SUMS file Fledge::Runtimes checks
      #        runtimes against in place of the release's (default: +nil+,
      #        the release's).
      # [gemspec_loads] What tells Fledge::Bundle the files evaluating a
      #                 project's gemspec loads (default:
      #                 Fledge::Bundle::GemspecLoads, which starts a Ruby
      #                 to see).
      # [phone] The Fledge::MobilePlatform whose project to write in
      #         place of this computer's app, as <tt>fledge ios
      #         project</tt> does (default: +nil+, the desktop app).
      # [name] The command each line of an error begins with (default:
      #        <tt>fledge build</tt>, or <tt>fledge PHONE project</tt>).
      # [fledge] The Fledge an app that sets +build-tools+ gets
      #          (default: the running one, Fledge::Assembly::FledgeTool).
      def initialize(out:, err:, env: ENV, host: Gem::Platform.local, ruby: RUBY_VERSION, sums: nil, gemspec_loads: Bundle::GemspecLoads.new,
        phone: nil, name: nil, fledge: Assembly::FledgeTool.new
      )
        @out = out
        @err = err
        @env = env
        @settings = Settings.new(env)
        @host = host
        @ruby = ruby
        @sums = sums
        @gemspec_loads = gemspec_loads
        @phone = phone
        @fledge = fledge
        @bundle = nil # : Bundle?
        @name = name || (phone ? phone.project_command : "fledge build")
      end

      # Runs the command with the arguments after +build+, and returns
      # the exit status: 0 when every target built, 1 otherwise. Raises
      # Fledge::UsageError for arguments it cannot make sense of.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   Fledge::CLI::Build.new(out: $stdout, err: $stderr).call(["--out", "/tmp/builds", "my_app"]) # => 0
      #--
      # SPDX-SnippetEnd
      #++
      def call(argv)
        phone = @phone
        words = phone ? [phone.name, "project"] : ["build"]
        perform(Options.of(CommandLine.values_of(words, argv)))
      end

      # Runs the command as +options+ ask, and returns the exit status:
      # 0 when every target built, 1 otherwise. Raises Fledge::UsageError
      # for a phone's name with no such folder.
      def perform(options)
        computer = Platform.local(@host)
        @cross = CrossBuild.new(computer:, target: options.target ? Platform.find(options.target) : computer)
        platform = @cross.target
        from = options.from&.then { |path| BuiltApp.at(path, platform:, runtimes: finder) unless @cross.cross? }
        phone = @phone
        gone(options.path) unless phone
        app = App.at(options.path)
        warn_of_licenses(app)
        check_target(app, options) unless phone
        unless phone
          Installers.check(app, platform)
          Packages.for(app, platform).check
          @fledge.check if app.config.build_tools
        end
        signing = phone ? nil : signing(options, computer, platform)
        @disk = phone ? phone.disk(computer) : @cross.disk
        project = ProjectFiles.new(app, skip: [out_dir(app, options.out)], disk: @disk).ask
        if from then build_from(from.adopt(app), project, from, platform, options.out, signing)
        # A phone's app runs one program: App#main.
        elsif phone then build_project(app.with(programs: [app.main]), project, phone, computer, options.out)
        else build(app, project, platform, options.out, signing)
        end
        0
      rescue UsageError
        raise
      rescue Error => e
        e.message.each_line { |line| @err.puts "#{@name}: #{line.chomp}" }
        1
      end

      # Warns of each identifier in fledge.kdl's license that RubyGems
      # doesn't know (LicenseExpression.warnings).
      private def warn_of_licenses(app)
        LicenseExpression.warnings(app.config.license.to_s).each { |warning| @err.puts "#{@name}: warning: #{Config::FILE}'s license names #{warning}" }
      end

      # Raises Fledge::UsageError for a +path+ that names a phone and no
      # file, as <tt>fledge build ios</tt> did when it wrote the phone's
      # project, and says which command writes it now.
      private def gone(path)
        return unless MobilePlatform.names.include?(path) && !File.exist?(path)

        raise UsageError, "builds the app for this computer, and finds no #{path} here to build. " \
          "Write the phone's project with fledge #{path} project."
      end

      # The signer +options+ ask for on +host+ (Fledge::Signing.for), or
      # +nil+. FLEDGE_SIGN_COMMAND stands for <tt>--sign-command</tt> in a
      # Windows build whose command line asks for no signing of its own,
      # as an environment variable gives a default an option overrides.
      # Refuses what a build for another platform can't do, before
      # anything is downloaded.
      private def check_target(app, options)
        @cross.check(app, options, sign_command: @settings.sign_command) do
          bundle(app).check_locks(@cross.target) if app.gemfile
        end
      end

      private def bundle(app)
        @bundle ||= Bundle.new(app, gemspec_loads: @gemspec_loads)
      end

      private def signing(options, computer, platform)
        command = options.sign_command
        command ||= @settings.sign_command if computer.windows? && platform.windows? && !options.sign
        Signing.for(platform, options.sign, command:, notarize: options.notarize, env: @env, log: @err)
      end

      # The finder of runtimes, as the settings have it.
      private def finder(**)
        Runtimes.new(folder: @settings["runtime.dir"], unchecked: @settings.on?("runtime.unchecked"), mirror: @settings["runtime.mirror"],
          cache_home: @settings["cache.home"], log: @err, sums: @sums, env: @env, **)
      end

      private def build(app, project, platform, out, signing)
        out_dir = out_dir(app, out)
        runtimes = finder(opt_in: app.config.opt_in_components?)
        work_folder do |work|
          gems = gems_for(app, project, runtimes, work)
          runtime = runtimes.archive(platform)
          contents = same_ruby(RuntimeContents.read(runtime), platform)
          files = gems ? advising(contents, gems) { gems.for(platform, runtime: contents) } : [] # : Array[Entry]
          gems&.notes&.each { |note| @err.puts note }
          gems&.warnings&.each { |warning| @err.puts "#{@name}: warning: #{warning}" }
          app_files = gems ? gems.app_files : {} # : Hash[String, String]
          replacements = gems ? gems.replacements : {} # : Hash[String, String]
          say_obligations(app, platform, contents, libraries: gems&.shipped_libraries, dlls: gems&.shipped_dlls)
          say_tools_left_out(app, platform)
          written(Assembly.new(app:, platform:, runtime:, out: out_dir, app_files:, replacements:, files:, signing:, bundler: gems&.bundler,
            visual_c_runtime: gems&.visual_c_runtime || [], log: @err, project:, needs: gems&.needs || [], **@settings.appimage, fledge: @fledge, installers: @cross.installers?, disk: @cross.disk,
            seal: @cross.seal(app, runtimes:, work:)), out_dir, app)
        end
      end

      # Builds +app+ from the built app +from+: with its runtime
      # and gems, downloading, installing, and compiling nothing.
      private def build_from(app, project, from, platform, out, signing)
        say_obligations(app, platform, from)
        out_dir = out_dir(app, out)
        written(Assembly.new(app:, platform:, runtime: from.path, out: out_dir, files: from.files, signing:, from:, bundler: from.bundler,
          visual_c_runtime: from.visual_c_runtime, log: @err, project:, **@settings.appimage, fledge: @fledge), out_dir, app)
      end

      # Says what the project's accept-additional-license-obligations
      # puts in the app (ObligationsReport), in one block. The +holder+ of
      # the runtime, its RuntimeContents or a BuiltApp, is asked for its
      # bill of materials only when the project chose the opt-in runtime.
      private def say_obligations(app, platform, holder = nil, libraries: nil, dlls: nil)
        report = ObligationsReport.new(config: app.config, platform:, holder:, libraries: libraries || {}, dlls: dlls || {})
        report.lines.each { |line| @err.puts line }
      end

      # Says, for an +app+ that sets build-tools on a +platform+ whose
      # opt-in runtime it isn't on, which tool its tools folder leaves
      # out, and the line that would put it there.
      private def say_tools_left_out(app, platform)
        return unless app.config.build_tools
        return if Assembly::BuildTools.unless_opt_in(platform, app.config.opt_in_components?).empty?

        @err.puts "build-tools leaves NSIS out of the app's tools folder, since its makensis holds LZMA's compressor, which is under the CPL-1.0 and which only an app on " \
          "the opt-in runtime may contain. Without NSIS, fledge build --from this app writes no setup program. " \
          "To have NSIS in the app, write #{Config::AdditionalLicenseObligations::EXAMPLE} in fledge.kdl."
      end

      # Writes +assembly+'s archive and installers, each with its checksum
      # file, and prints each one's path in the folder +out_dir+, which is
      # absolute, since the person may use it from another folder than the build ran in.
      private def written(assembly, out_dir, app)
        paths = [assembly.call, *assembly.beside_archive]
        [@cross.signature(app), @cross.left_out(app)].compact.each { |line| @err.puts "#{@name}: #{line}" }
        paths.each do |path|
          Checksum.write(path)
          @out.puts File.join(out_dir, File.basename(path))
        end
      end

      # The folder +out+, as an absolute path, which may not be +app+'s.
      private def out_dir(app, out)
        out_dir = File.expand_path(out)
        raise Error, "--out can't be the app's own folder, #{out}" if out_dir == app.root

        out_dir
      end

      # Writes +phone+'s project for +app+ (Fledge::MobileProject), on the
      # computer +host+, with the app's gems, each its pure-Ruby build.
      private def build_project(app, project, phone, host, out)
        phone.check_host(host)
        out_dir = out_dir(app, out)

        runtimes = finder(opt_in: app.config.opt_in_components?)
        writer = MobileProject.for(phone)
        build_folders(host) do |work, names|
          gems = gems_for(app, project, runtimes, work)
          runtime = runtimes.archive(phone)
          contents = same_ruby(RuntimeContents.read(runtime, under: writer.ruby_under), phone)
          say_obligations(app, phone, contents)
          written = advising(contents, gems) do
            files = gems ? gems.for(phone, runtime: contents) : [] # : Array[Entry]
            gems&.notes&.each { |note| @err.puts note }
            app_files = gems ? gems.app_files(force_ruby_platform: true) : {} # : Hash[String, String]
            gem_folders = gems ? gems.gem_folders : {} # : Hash[String, String]
            writer.new(app:, runtime:, out: out_dir, app_files:, files:, extensions: extensions(app, gems, phone, host, runtimes, work, contents, names),
              host: MobileProject::Host.for(app, phone, gems:, work:), bundler: gems&.bundler, log: @err, gem_folders:, project:).call
          end
          folder = File.join(out_dir, File.basename(written))
          @out.puts folder
          step = phone.next_step(host, folder:, app: app.name)
          @err.puts "#{@name}: #{step}" if step
        end
      end

      # Yields, and, when the block fails over some of +gems+ (the app's
      # AppGems, or +nil+), says first which of them the runtime whose
      # RuntimeContents are +contents+ carries at another version than the
      # lockfile's (CarriedVersions).
      private def advising(contents, gems)
        yield
      rescue GemError => e
        raise CarriedVersions.new(contents.gems).advised(e, gems ? gems.locked : [])
      end

      # The runtime +contents+ for +platform+, when its Ruby has the minor
      # version of the Ruby running the build. Fledge has no default Ruby:
      # an app runs on the Ruby its developer runs it with, as Briefcase
      # and PyInstaller package the Python that runs them, at the patch
      # level of Fledge's runtime. Raises Fledge::Error otherwise.
      private def same_ruby(contents, platform)
        return contents if minor(contents.ruby_version) == minor(@ruby)

        raise Error, "You are running Ruby #{@ruby}, and Fledge #{VERSION}'s runtime for #{platform} is Ruby #{contents.ruby_version}.\n" \
          "An app runs on the Ruby you build it with: run fledge build with Ruby #{minor(contents.ruby_version)}, " \
          "or use a Fledge release that has a runtime for Ruby #{minor(@ruby)}."
      end

      # The major and minor version of the Ruby version +version+.
      private def minor(version)
        version.split(".").first(2).join(".")
      end

      # The compiler of the app's gems' extensions for +phone+, against the
      # runtime whose RuntimeContents are +contents+, or +nil+ for an app with
      # none.
      private def extensions(app, gems, phone, host, runtimes, work, contents, names)
        return nil unless gems

        packages = gems.extension_packages
        return nil if packages.empty?

        MobileExtensions.new(platform: phone, packages:, build_args: gems.extension_build_args, host:, runtimes:,
          work: File.join(work, "mobile-extensions"), log: @err, gem_dir: contents.gem_dir, env: @env,
          dependencies: gems.extension_dependencies, names:, hidden: (hidden(app, work) if phone.name == "ios"), **@settings.android)
      end

      # The app's gems, for an app with a Gemfile: Fledge keeps the gems it
      # downloads beside its runtimes, in <tt>~/.cache/fledge/gems</tt>,
      # and the git repositories it fetches in <tt>~/.cache/fledge/git</tt>,
      # and compiles gems for the platform it runs on.
      private def gems_for(app, project, runtimes, work)
        return nil unless app.gemfile

        cache = File.dirname(runtimes.cache)
        fetcher = GemFetcher.new(cache: File.join(cache, "gems"), project: app.root, log: @err, env: @env)
        checkouts = GitCheckout.new(cache: File.join(cache, "git"), work:, log: @err)
        AppGems.new(app:, bundle: bundle(app), fetcher:, checkouts:, compiler: @cross.compiler(compiler(app, runtimes, work)), system32: VisualCRuntime.system32(@env),
          project:, disk: @disk)
      end

      # Makes the build's work folder, where gems compile, in the
      # computer's temporary folder, yields it, and removes it. Its path
      # names each folder by its long name (Fledge::LongPath), whatever
      # +TMP+ says: a gem's build may escape it for a POSIX shell and run
      # that through cmd.exe, as mini_portile2 does, where an 8.3 name's
      # escaped tilde names no file.
      private def work_folder(&)
        Dir.mktmpdir("fledge-build", LongPath.of(Dir.tmpdir), &)
      end

      # Yields a build's work folder and, for a phone's build, the names
      # with no space in them its compilers take
      # (MobileExtensions::SpacelessNames), and removes both.
      private def build_folders(host)
        work_folder do |work|
          MobileExtensions::SpacelessNames.open(host:) { |names| yield work, names }
        end
      end

      private def compiler(app, runtimes, work)
        platform = Platform.local(@host)
        NativeBuild.new(platform:, runtimes:, work:, log: @err, env: @env, hidden: (platform.os == "darwin") ? hidden(app, work) : HiddenFolders.new([]))
      end

      # This Mac's folders, which no file it compiles for +app+ in +work+
      # may tell of.
      private def hidden(app, work)
        HiddenFolders.of(app.root, work, env: @env)
      end
    end
  end
end
