# frozen_string_literal: true

require_relative "../app"
require_relative "../app_around"
require_relative "../archive"
require_relative "../assembly"
require_relative "../built_app"
require_relative "../checksum"
require_relative "../cross_build"
require_relative "../entitlements"
require_relative "../error"
require_relative "../install_scripts"
require_relative "../installers"
require_relative "../license_expression"
require_relative "../mac_bundle/project_keys"
require_relative "../mobile_platform"
require_relative "../mobile_project"
require_relative "../obligations_report"
require_relative "../packages"
require_relative "../platform"
require_relative "../project_files"
require_relative "../signing"
require_relative "../vendored_gems"
require_relative "build/options"
require_relative "command_line"
require_relative "workshop"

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
      # [around] The Fledge::AppAround that this Fledge is in, whose compiled
      #          gems the app gets before any is compiled (default: the one
      #          that it finds).
      def initialize(out:, err:, env: ENV, host: Gem::Platform.local, ruby: RUBY_VERSION, sums: nil, gemspec_loads: Bundle::GemspecLoads.new,
        phone: nil, name: nil, fledge: Assembly::FledgeTool.new, around: AppAround.find
      )
        @out = out
        @err = err
        @env = env
        @workshop = Workshop.new(err:, env:, host:, ruby:, sums:, gemspec_loads:, around:)
        @phone = phone
        @fledge = fledge
        @unsigned = nil # : String?
        @project_keys = {} # : Hash[String, PropertyList::value]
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
        computer = @workshop.computer
        @cross = CrossBuild.new(computer:, target: options.target ? Platform.find(options.target) : computer, env: @env)
        platform = @cross.target
        from = options.from&.then { |path| BuiltApp.at(path, platform:, runtimes: @workshop.runtimes) unless @cross.cross? }
        phone = @phone
        gone(options.path) unless phone
        app = App.at(options.path)
        platform = app.on(platform)
        warn_of_licenses(app)
        check_target(app, options) unless phone
        @project_keys = MacBundle::ProjectKeys.of(app) if !phone && platform.os == "darwin"
        unless phone
          Installers.check(app, platform)
          Packages.for(app, platform).check
          InstallScripts.for(app, platform).check
          @fledge.check if app.config.build_tools
        end
        signing = phone ? nil : signing(app, options, platform)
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
      # build of a Windows app whose command line asks for no signing of its
      # own, as an environment variable gives a default an option overrides.
      # Refuses what a build for another platform can't do, before
      # anything is downloaded.
      private def check_target(app, options)
        @cross.check(app, options, sign_command: settings.sign_command) do
          @workshop.bundle(app).check_locks(@cross.target) if app.gemfile
        end
      end

      private def signing(app, options, platform)
        command = options.sign_command
        command ||= settings.sign_command if platform.windows? && !options.sign
        Signing.for(platform, options.sign, command:, notarize: options.notarize, env: @env, log: @err, grant: grant(app, options, platform))
      end

      # What the project's entitlements come to for the Mac app a build
      # signs, or +nil+ where there is nothing to grant, after telling the
      # developer what the app goes without.
      private def grant(app, options, platform)
        path = options.provisioning_profile
        raise Error, Signing::NO_PROFILE if path && platform.os != "darwin"
        return unless platform.os == "darwin"

        entitlements = Entitlements.of(app)
        @unsigned = entitlements.unsigned unless options.sign
        identity = options.sign
        return if identity.nil? || (entitlements.none? && path.nil?)

        grant = Entitlements::Grant.new(app, entitlements, certificate: MacSigning::Certificate.new(identity),
          profile: path ? ProvisioningProfile.at(path) : ProvisioningProfile::None.new, notarized: !options.notarize.nil?, project_keys: @project_keys).check
        grant.notes.each { |note| @err.puts "#{@name}: #{note}" }
        grant
      end

      # The settings of the environment.
      private def settings
        @workshop.settings
      end

      private def build(app, project, platform, out, signing)
        out_dir = out_dir(app, out)
        runtimes = @workshop.runtimes_for(app)
        @workshop.folder do |work|
          @workshop.bundle(app) if app.gemfile
          runtime = runtimes.archive(platform)
          contents = @workshop.contents(runtime, platform)
          @workshop.say_ruby(runtimes, platform)
          ruby = runtimes.choice(platform)
          check_tools(app, ruby, contents)
          store = store_for(app, platform, runtimes, contents)
          kept = store ? VendoredGems::Desktop.new(store, platform) : VendoredGems::Desktop::None.new
          native = @workshop.reusing(@workshop.compiler(app, runtimes, work, platform:), runtimes, contents, work)
          gems = gems_for(app, project, runtimes, work, @cross.compiler(native, kept:), reusing: !@cross.cross?)
          files = gems ? @workshop.advising(contents, gems) { gems.for(platform, runtime: contents) } : [] # : Array[Entry]
          files += manifests(app, gems, platform, runtimes, contents)
          gems&.notes&.each { |note| @err.puts note }
          store&.notes&.each { |note| @err.puts note }
          gems&.warnings&.each { |warning| @err.puts "#{@name}: warning: #{warning}" }
          app_files = gems ? gems.app_files : {} # : Hash[String, String]
          replacements = gems ? gems.replacements : {} # : Hash[String, String]
          say_obligations(app, platform, contents, libraries: gems&.shipped_libraries, dlls: gems&.shipped_dlls)
          say_tools_left_out(app, platform)
          written(Assembly.new(app:, platform:, runtime:, out: out_dir, app_files:, replacements:, files:, signing:, bundler: gems&.bundler,
            visual_c_runtime: gems&.visual_c_runtime || [], log: @err, project:, needs: gems&.needs || [], **settings.installers, fledge: @fledge, installers: @cross.installers(app), cross: @cross.cross?, disk: @cross.disk, makensis: @cross.makensis(app, runtimes:, work:),
            seal: @cross.seal(app, runtimes:, work:), ruby:, project_keys: @project_keys), out_dir, app, signed: !signing.nil?)
        end
      end

      # What says, in an +app+ that sets build-tools, where it has the compiled
      # files of +gems+, for the Fledge in it.
      private def manifests(app, gems, platform, runtimes, contents)
        found = gems&.manifests if app.config.build_tools
        found ? found.entries(@workshop.ruby(platform, runtimes, contents)) : []
      end

      # Builds +app+ from the built app +from+: with its runtime
      # and gems, downloading, installing, and compiling nothing.
      private def build_from(app, project, from, platform, out, signing)
        ruby = from.ruby
        ruby.note&.then { |note| @err.puts note }
        check_tools(app, ruby.chosen, ruby)
        say_obligations(app, platform, from)
        out_dir = out_dir(app, out)
        written(Assembly.new(app:, platform:, runtime: from.path, out: out_dir, files: from.files, signing:, from:, bundler: from.bundler,
          visual_c_runtime: from.visual_c_runtime, log: @err, project:, **settings.installers, fledge: @fledge, ruby: ruby.chosen, project_keys: @project_keys), out_dir, app, signed: !signing.nil?)
      end

      # Raises Fledge::Error when +app+ sets build-tools and Fledge couldn't
      # start on +ruby+, the Fledge::RubyChoice that isn't the tested one, or
      # +nil+. The +holder+ of that ruby is a runtime's RuntimeContents or a
      # BuiltApp::KeptRuby.
      private def check_tools(app, ruby, holder)
        @fledge.check_ruby(holder.library, ruby) if ruby && app.config.build_tools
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
      private def written(assembly, out_dir, app, signed:)
        paths = [assembly.call, *assembly.beside_archive]
        [@cross.signature(app, signed:), @unsigned, @cross.left_out(app)].compact.each { |line| @err.puts "#{@name}: #{line}" }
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

        runtimes = @workshop.runtimes_for(app)
        writer = MobileProject.for(phone)
        @workshop.folders do |work, names|
          @workshop.bundle(app) if app.gemfile
          runtime = runtimes.archive(phone)
          contents = @workshop.contents(runtime, phone, under: writer.ruby_under)
          @workshop.say_ruby(runtimes, phone)
          store = store_for(app, phone, runtimes, contents)
          kept = store ? VendoredGems::Phone.new(store) : VendoredGems::Phone::None.new
          gems = gems_for(app, project, runtimes, work, @workshop.compiler(app, runtimes, work), kept:)
          say_obligations(app, phone, contents)
          written = @workshop.advising(contents, gems) do
            files = gems ? gems.for(phone, runtime: contents) : [] # : Array[Entry]
            gems&.notes&.each { |note| @err.puts note }
            store&.notes&.each { |note| @err.puts note }
            app_files = gems ? gems.app_files(force_ruby_platform: true) : {} # : Hash[String, String]
            gem_folders = gems ? gems.gem_folders : {} # : Hash[String, String]
            writer.new(app:, runtime:, out: out_dir, app_files:, files:, extensions: gems && @workshop.extensions(app, gems, phone, runtimes, work, contents, names, kept:),
              host: MobileProject::Host.for(app, phone, gems:, work:), bundler: gems&.bundler, log: @err, gem_folders:, project:).call
          end
          folder = File.join(out_dir, File.basename(written))
          @out.puts folder
          step = phone.next_step(host, folder:, app: app.name)
          @err.puts "#{@name}: #{step}" if step
        end
      end

      # The gems of +app+, or +nil+ for an app with no Gemfile, compiled with
      # +compiler+, but for those that +kept+ holds for a phone.
      private def gems_for(app, project, runtimes, work, compiler, **)
        @workshop.gems(app, project:, runtimes:, work:, compiler:, disk: @disk, **) if app.gemfile
      end

      # The VendoredGems of +app+ for +platform+, or +nil+ for an app with no
      # Gemfile, for a platform that fledge vendor compiles nothing for, and
      # for a Mac app that ships libraries of this computer's: a gem's run
      # paths lead to those, and a file of fledge vendor's has lost them.
      private def store_for(app, platform, runtimes, contents)
        return unless app.gemfile

        mac = platform.to_s == "arm64-darwin" && app.config.shipped_libraries("darwin").empty?
        @workshop.vendored(VendoredGems::Folder.new(app.root, platform), platform, runtimes, contents) if mac || platform.to_s == "ios"
      end
    end
  end
end
