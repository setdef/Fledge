# frozen_string_literal: true

require "bundler"
require "fileutils"
require_relative "app"
require_relative "app_image"
require_relative "command"
require_relative "config"
require_relative "entry"
require_relative "error"
require_relative "evaluation"
require_relative "installers"
require_relative "mac_bundle"
require_relative "msix"
require_relative "nsis"
require_relative "platform"
require_relative "runtimes"
require_relative "sbom"
require_relative "version"
require_relative "assembly"
require_relative "chosen_ruby"

module Fledge
  # An app <tt>fledge build</tt> wrote, which <tt>fledge build --from</tt>
  # builds another app from.
  #
  # A built app already holds a runtime and the gems its Gemfile.lock
  # locks, each built for its platform. A project that needs no other
  # gems becomes an app by copying it, as electron-builder's
  # <tt>--prepackaged</tt> packages an Electron already laid out and
  # LÖVE's fused game is a copy of LÖVE: nothing is downloaded, resolved,
  # or compiled.
  #
  # This class reads the app's <tt>fledge.cfg</tt>, whose first line names
  # the Fledge release and the platform that built it
  # (Assembly#launch_config), and refuses an app another release built,
  # since its launcher and its <tt>fledge.cfg</tt> are that release's, or
  # one for another platform. It hands
  # Fledge::Assembly what a runtime archive would give (#unpack): the
  # app's runtime and gems, without its project, its <tt>fledge.cfg</tt>,
  # its programs, or the files that carry its identity; and the files
  # Bundler needs to set up the app's gems for another project (#files):
  # its Gemfile and lockfile, its <tt>.bundle</tt> settings, Bundler's
  # <tt>vendor/cache</tt>, and the folders inside its project that its
  # lockfile takes gems from. On Windows a program carries its app's
  # identity in its resources, which writing another's adds to but can't
  # take away, so a new program comes from the app's own tools folder, which
  # an app built with +build-tools+ carries (Assembly::BuildTools), or else
  # from the runtime this Fledge would use, when this computer has it
  # (Runtimes#at_hand), and never from a download. The tools folder of the
  # app stays behind: a new app carries one only when it asks.
  #
  # Use it through <tt>fledge build --from</tt>.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   from = Fledge::BuiltApp.at("dist/Player-x86_64-linux", platform: Fledge::Platform.local, runtimes: Fledge::Runtimes.new)
  #   app = from.adopt(Fledge::App.at("game"))
  #   app.gemfile # => "Gemfile"
  #--
  # SPDX-SnippetEnd
  #++
  class BuiltApp
    # The first line of a <tt>fledge.cfg</tt> this Fledge wrote, with the
    # release and the platform it names.
    HEADER = /\A# Written by fledge build (\S+) for (\S+):/

    # The line of a <tt>fledge.cfg</tt> for glibc Linux that names the
    # glibc the app needs (Assembly.launch_config).
    GLIBC = /^# Needs glibc (\S+) or newer/

    # What <tt>fledge build --from</tt> says to a project that has gems
    # of its own.
    GEMS = "--from builds no gems: build this project with fledge build"

    # The app <tt>fledge build</tt> wrote at +path+, for +platform+, the
    # computer's: the folder it wrote, the folder that holds the app's
    # +app+ folder, which on macOS a windowed app's <tt>.app</tt> has
    # inside it, or that <tt>.app</tt>. +runtimes+ may have the app's
    # runtime at hand. Raises Fledge::Error when the folder is not an
    # app's, another Fledge release built the app, or it is for another
    # platform.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::BuiltApp.at("dist/Player-x86_64-linux", platform: Fledge::Platform.local, runtimes: Fledge::Runtimes.new).path
    #   # => "/home/you/dist/Player-x86_64-linux"
    #--
    # SPDX-SnippetEnd
    #++
    def self.at(path, platform:, runtimes:)
      full = File.expand_path(path)
      raise Error, "--from #{path} is not a folder. Give it the folder of an app fledge build wrote, such as dist/NAME-PLATFORM." unless File.directory?(full)

      bundle = bundle_in(full)
      contents = bundle ? File.join(bundle, "Contents", "Resources") : full
      config = File.join(contents, Assembly::CONFIG)
      raise Error, "--from #{path} is not an app fledge build wrote: it has no #{Assembly::CONFIG}" unless File.file?(config)

      new(given: path, contents:, bundle:, config: File.read(config), platform:, runtimes:)
    end

    # The <tt>.app</tt> that is +folder+, the one it holds, or the one
    # whose +app+ folder it holds, whose Resources hold a
    # <tt>fledge.cfg</tt>; +nil+ for any other folder.
    private_class_method def self.bundle_in(folder) # :nodoc:
      config = File.join(folder, Assembly::CONFIG)
      return bundle_around(File.dirname(File.realpath(config))) if File.file?(config)

      candidates = folder.end_with?(".app") ? [folder] : Dir.glob("*.app", base: folder).map { |name| File.join(folder, name) }
      found = candidates.select { |bundle| File.file?(File.join(bundle, "Contents", "Resources", Assembly::CONFIG)) }
      found.first if found.size == 1
    end

    # The <tt>.app</tt> whose Resources +contents+ is, or +nil+. A program
    # in a bundle finds its +app+ folder there by its real path, or
    # through the link beside the bundle's executable
    # (MacBundle::LINKED), which the real path of <tt>fledge.cfg</tt>
    # leads back from.
    private_class_method def self.bundle_around(contents) # :nodoc:
      contents.delete_suffix("/Contents/Resources") if contents.end_with?(".app/Contents/Resources")
    end

    # Reads the app whose runtime and project are in +contents+, inside
    # +bundle+ when it is one, as +config+, its <tt>fledge.cfg</tt>, says.
    def initialize(given:, contents:, bundle:, config:, platform:, runtimes:)
      @given = given
      @contents = contents
      @bundle = bundle
      @platform = platform
      check(config[HEADER, 1], config[HEADER, 2])
      @opt_in = config.lines(chomp: true).intersect?([Assembly::OPT_IN, Assembly::EARLIER_OPT_IN])
      @ruby = KeptRuby.new(given, contents:, config:)
      @runtimes = runtimes.with(opt_in: @opt_in, chosen: @ruby.chosen&.then { |choice| ChosenRuby.new(choice) })
      @gemfile = config[/^gemfile = (.+)$/, 1]
      @bundler = config[/^bundler = (.+)$/, 1]
      @system_libraries = config[/^system_libraries = (.+)$/, 1].to_s.split
      @system_typelibs = config[/^system_typelibs = (.+)$/, 1].to_s.split
      @visual_c_runtime = config[/^visual_c_runtime = (.+)$/, 1].to_s.split
      @macos_minimum = config[/^macos_minimum = (.+)$/, 1]
      @glibc = config[GLIBC, 1]
      if platform.linux_floor(opt_in: @opt_in) && @glibc.nil?
        raise Error, "--from #{given} was built by an earlier Fledge, which did not record the glibc its compiled files need. " \
          "Build from an app this Fledge built."
      end
      @identifiers = config.scan(/^identifier = (.+)$/).flatten
      main = config[/^#{Assembly::MAIN_PROGRAM}(.+)$/, 1]
      raise Error, "--from #{given} is not an app fledge build wrote: its #{Assembly::CONFIG} names no main program" unless main

      @main = main
      @programs = config.scan(/^\[(.+)\]$/).flatten
      @programs = [main] if @programs.empty?
      raise Error, "--from #{given} is not an app fledge build wrote: it has no program #{main}" unless File.file?(program)
    end

    # The app's folder, as the person gave it.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   from.path # => "dist/Player-x86_64-linux"
    #--
    # SPDX-SnippetEnd
    #++
    def path
      @given
    end

    # The app's ruby, a BuiltApp::KeptRuby, which an app built from it keeps.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   from.ruby.release.to_s # => "outfit-rb/builds 1.0.2"
    #--
    # SPDX-SnippetEnd
    #++
    attr_reader :ruby

    # The version of the Bundler the app runs with in place of its
    # runtime's own, which its gem folder holds, as its
    # <tt>fledge.cfg</tt> names it (Assembly.launch_config), or +nil+ for
    # the runtime's own. A new app runs with the same Bundler, as it runs
    # with the same Gemfile and lockfile.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   from.bundler # => "4.0.19"
    #--
    # SPDX-SnippetEnd
    #++
    attr_reader :bundler

    # The DLLs of Microsoft's Visual C++ runtime the app's gems need and
    # the app does not carry, which its launcher looks for in System32, as
    # its <tt>fledge.cfg</tt> names them (Assembly.launch_config). A new
    # app has the same gems, so its launcher looks for the same DLLs.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   from.visual_c_runtime # => ["msvcp140.dll", "vcruntime140.dll"]
    #--
    # SPDX-SnippetEnd
    #++
    attr_reader :visual_c_runtime

    # The glibc the app needs, the newest any of its compiled files
    # needs, which the build that compiled its gems read from them and
    # recorded in its <tt>fledge.cfg</tt> (Assembly.launch_config), or
    # +nil+ on a platform without glibc. A new app has the same gems, so
    # it needs at least the same glibc, and <tt>--from</tt> takes it from
    # the record, since its computer may have no tool that reads the
    # files. An app whose <tt>fledge.cfg</tt> records none, which an
    # earlier Fledge built, is refused (BuiltApp.at): the runtime's floor
    # would say too little for a gem compiled on a newer Linux.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   from.glibc # => "2.34"
    #--
    # SPDX-SnippetEnd
    #++
    attr_reader :glibc

    # The software bill of materials of the app's runtime, which a new app
    # keeps. Raises Fledge::Error when the app's +notices+ folder has lost
    # it, or holds a damaged one.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   from.sbom.opt_in_only.map(&:name) # => ["libfuse", "libxcrypt"]
    #--
    # SPDX-SnippetEnd
    #++
    def sbom
      file = File.join(@contents, Sbom::PATH)
      raise Error, "--from #{@given} has no #{Sbom::PATH}, which fledge build put in it. Build from an app that keeps its notices folder." unless File.file?(file)

      referred = File.join(@contents, Sbom::REFERRED)
      Sbom.new(File.read(file, encoding: Encoding::UTF_8), @given, referred: (File.read(referred, encoding: Encoding::UTF_8) if File.file?(referred)))
    end

    # +app+, the project to build, as an app built from this one: with
    # this app's Gemfile, and on Linux the system libraries its gems load
    # and the typelibs they load, with those the project's own
    # <tt>fledge.kdl</tt> lists, which its program may load through the
    # same gems.
    # Raises Fledge::Error when the project has gems of its own, a
    # <tt>fledge.kdl</tt> key that changes the runtime or the gems, or a
    # file where this app keeps one Bundler needs, or when this app's own
    # project is one of its gems.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   from.adopt(Fledge::App.at("game")).gemfile # => "Gemfile"
    #--
    # SPDX-SnippetEnd
    #++
    def adopt(app)
      root = app.root
      raise Error, GEMS if app.gemfile || !Dir.glob("*.gemspec", base: root).empty?

      config = app.config
      same_runtime(config, root)
      ruby.check(config.ruby, File.join(root, Config::FILE))
      check_macos(config, root)
      check_setup_program(app)
      libraries = config.system_libraries("linux")
      shipped = config.shipped_libraries("darwin")
      key = {
"program nodes" => config.programs,
"system-libraries" => (libraries unless libraries.empty?),
"libraries" => (shipped unless shipped.empty?),
"visual-c-runtime" => config.visual_c_runtime,
"opt-in-components" => config.opt_in_components? && !@opt_in,
"ios" => config.ios,
"android" => config.android,
}.find { |_, value| value }&.first
      if key
        raise Error, "#{File.join(root, Config::FILE)} has #{key}, which changes the runtime or the gems, and --from keeps #{@given}'s. " \
          "Build this project with fledge build."
      end

      (kept - App::NEVER_SHIPPED).each do |path|
        full = File.join(root, path)
        raise Error, "#{root} holds #{path}, which --from takes from #{@given}. Remove it, or build with fledge build." if File.exist?(full) || File.symlink?(full)
      end
      app.with(gemfile: @gemfile, config: config.with(linux: linux(config)))
    end

    # The +linux+ node of the new app, whose project's is +config+'s: the
    # libraries and typelibs this app's gems load, with the project's own
    # typelibs and its settings of the <tt>.deb</tt> and the <tt>.rpm</tt>, or +nil+ for none of them.
    private def linux(config)
      changelog = config.linux&.deb_changelog
      typelibs = (@system_typelibs + config.system_typelibs("linux")).uniq
      deb_depends = config.deb_depends("linux")
      rpm_depends = config.rpm_depends("linux")
      return nil if [@system_libraries, typelibs, deb_depends, rpm_depends].all?(&:empty?) && changelog.nil?

      Config::Linux.new(system_libraries: @system_libraries, system_typelibs: typelibs, deb_depends:, deb_changelog: changelog, rpm_depends:)
    end

    # The entries of the built app's +app+ folder that set up its gems,
    # with paths relative to the folder that holds it, as
    # Fledge::Assembly takes them: the Gemfile, its lockfile, Bundler's
    # settings and cache, and each folder inside the project the lockfile
    # takes a gem from. Raises Fledge::Error when the project is itself one
    # of the gems.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   from.files.map(&:path).first(2) # => ["app/Gemfile", "app/Gemfile.lock"]
    #--
    # SPDX-SnippetEnd
    #++
    def files
      kept.flat_map do |path|
        full = File.join(project, path)
        next [Entry.file("app/#{path}", File.binread(full), mode: File.executable?(full) ? 0o755 : 0o644)] unless File.directory?(full)

        [Entry.directory("app/#{path}"), *Entry.walk(full).map { |entry| entry.with(path: "app/#{path}/#{entry.path}") }]
      end
    end

    # What the app holds for a new app named +app_names+, as an unpacked
    # runtime gives it (Fledge::Assembly::RuntimeFolder), with +work+ for
    # what it unpacks or copies. Raises Fledge::Error on Windows when the
    # runtime is not at hand.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   from.unpack(app_names: ["Game"], work: Dir.mktmpdir).tools # => nil
    #--
    # SPDX-SnippetEnd
    #++
    def unpack(app_names:, work:)
      own = own_tools
      return Tree.new(self, launchers: own_launchers(own, work), tools: own, app_names:) if own

      archive = @runtimes.at_hand(@platform)
      if archive.nil? && @platform.windows?
        raise Error, "--from takes a Windows app's launchers from the tools folder of an app built with build-tools #true, " \
          "which #{@given} has not, or else from Fledge #{VERSION}'s runtime for #{@platform}, which this computer has not: " \
          "put #{Runtimes.kit_name(@platform, opt_in: @opt_in)} and the archive of Outfit's ruby it names in FLEDGE_RUNTIME_DIR, or build once without --from."
      end

      only = [Assembly::LAUNCHER, Assembly::WINDOWED_LAUNCHER].map { |name| @platform.executable(name) } + [Assembly::TOOLS]
      runtime = archive && Assembly::RuntimeFolder.new(archive, platform: @platform, app_names:, work:, only:)
      return Tree.new(self, launchers: -> (name) { runtime.launcher(name) }, tools: runtime.tools, app_names:) if runtime

      copy = launcher_copy(work)
      Tree.new(self, launchers: -> (_name) { copy }, tools: nil, app_names:)
    end

    # Raises Fledge::Error when the app was built on its platform's
    # opt-in runtime and +config+, the project's at +root+, doesn't
    # opt in: the new app keeps the old one's runtime. A project that
    # opts in, for an app built on the default runtime, is refused with
    # the nodes that change the runtime (#adopt).
    private def same_runtime(config, root)
      return unless @opt_in && !config.opt_in_components?

      raise Error, "--from #{@given} was built on #{@platform}'s opt-in runtime, which #{File.join(root, Config::FILE)} doesn't choose: " \
        "write #{Config::AdditionalLicenseObligations::EXAMPLE} there, or build this project with fledge build."
    end

    # The old app's compiled files may need the macOS that it needs, so the
    # new project may not have its app run on an older one.
    private def check_macos(config, root)
      needed = @macos_minimum or return
      return if Gem::Version.new(config.macos&.minimum_version || Platform::MACOS_MINIMUM) >= Gem::Version.new(needed)

      raise Error, "--from #{@given} needs macOS #{needed}, as its compiled files may, and #{File.join(root, Config::FILE)} has an app that " \
        "runs on an older one: write #{Config::Macos.line(needed)} there, or build this project with fledge build."
    end

    # Raises Fledge::Error when +app+, the project, gets a setup program
    # on Windows and the tools folder of this app, built with
    # +build-tools+, has no NSIS: <tt>build-tools</tt> puts NSIS in an
    # app only when its project chose +opt-in-components+, so an app
    # built on the default runtime can't write one.
    private def check_setup_program(app)
      folder = File.join(@contents, Assembly::TOOLS)
      return unless File.directory?(folder) && @platform.windows?
      return unless Installers.formats(app, @platform).include?("nsis")
      return if File.file?(File.join(folder, "nsis", Nsis::MAKENSIS))

      raise Error, "--from #{@given} can't write a setup program: its tools folder has no NSIS, which build-tools puts in an app only when the project " \
        "that built it chose opt-in-components, since NSIS's makensis holds LZMA's compressor, under the CPL-1.0. " \
        "To have --from write one, build #{@given} with #{Config::AdditionalLicenseObligations::EXAMPLE} in its fledge.kdl, " \
        "or leave nsis out of installers in #{File.join(app.root, Config::FILE)}."
    end

    # The app's own tools folder, which an app built with +build-tools+
    # holds (Assembly::BuildTools), when it has what <tt>--from</tt>
    # needs of it here: on Windows, the launchers too.
    private def own_tools
      folder = File.join(@contents, Assembly::TOOLS)
      return nil unless File.directory?(folder)
      return folder unless @platform.windows?

      launchers = [Assembly::LAUNCHER, Assembly::WINDOWED_LAUNCHER].map { |name| File.join(folder, @platform.executable(name)) }
      folder if launchers.all? { |launcher| File.file?(launcher) }
    end

    # The launchers in the app's own tools +folder+: on Windows, the ones
    # it carries; elsewhere, a copy of its program in +work+.
    private def own_launchers(folder, work)
      return -> (name) { File.join(folder, @platform.executable(name)) } if @platform.windows?

      copy = launcher_copy(work)
      -> (_name) { copy }
    end

    # Copies everything of the app into +folder+ but its project, its
    # <tt>fledge.cfg</tt>, its programs, and the files that carry its
    # identity: the runtime, the gems, and the notices. Raises
    # Fledge::Error when one of +app_names+ would collide with them.
    def copy_into(folder, app_names) # :nodoc:
      FileUtils.mkdir_p(folder)
      held.each do |name|
        taken = app_names.find { |app_name| name.casecmp?(@platform.executable(app_name)) }
        raise Error, "an app named #{taken} would collide with #{@given}'s #{name}. Give it another name." if taken

        FileUtils.copy_entry(File.join(@contents, name), File.join(folder, name), true)
      end
      @identifiers.each { |identifier| remove_desktop_files(folder, identifier) }
    end

    # The names in the app's folder that a new app keeps: not its tools
    # folder, which the new app holds only if it asks for its own, nor
    # anything an installer added to the folder it installed or mounts,
    # which would speak for the old app: a setup program's uninstaller
    # would remove the old app's shortcuts and registry key.
    private def held
      programs = @programs.map { |name| @platform.executable(name) }
      identity = @identifiers.flat_map { |identifier| ["#{identifier}.desktop", "#{identifier}.png"] }
      identity << "#{@main}.icns" if @bundle
      packaged = [Nsis::UNINSTALLER, *AppImage::ADDED, *Msix::ADDED]
      Dir.children(@contents).sort - ["app", Assembly::CONFIG, Assembly::TOOLS] - packaged - programs - identity
    end

    # Removes a Linux app's icons and the definitions of the file types it
    # defines, each named by its +identifier+, from +folder+ and the
    # folders they leave empty.
    private def remove_desktop_files(folder, identifier)
      files = Dir.glob("share/icons/hicolor/*/apps/#{identifier}.png", base: folder)
      files += Dir.glob("share/mime/packages/#{identifier}.xml", base: folder)
      files.each do |file|
        File.delete(File.join(folder, file))
        parent = File.dirname(file)
        while parent != "." && Dir.empty?(File.join(folder, parent))
          Dir.rmdir(File.join(folder, parent))
          parent = File.dirname(parent)
        end
      end
    end

    # A copy, in +work+, of the app's program, which is the runtime's
    # launcher: on macOS signed again ad hoc, so that it carries no
    # signature of the app's.
    private def launcher_copy(work)
      copy = File.join(work, "launcher", @platform.executable(Assembly::LAUNCHER))
      FileUtils.mkdir_p(File.dirname(copy))
      FileUtils.cp(program, copy, preserve: true)
      Command.run("codesign", "--force", "--sign", "-", copy, install: MacBundle::INSTALL) if @platform.os == "darwin"
      copy
    end

    # The app's main program.
    private def program
      bundle = @bundle
      return File.join(bundle, "Contents", "MacOS", @main) if bundle

      File.join(@contents, @platform.executable(@main))
    end

    # The app's project folder.
    private def project
      File.join(@contents, "app")
    end

    # The paths, relative to the project, that set up the app's gems.
    private def kept
      gemfile = @gemfile
      return [] unless gemfile

      lockfile = App::LOCKFILES.fetch(gemfile, "#{gemfile}.lock")
      paths = [gemfile, lockfile, ".bundle", "vendor/cache", *gem_folders(File.join(project, gemfile), File.join(project, lockfile))]
      paths.uniq.select { |path| File.exist?(File.join(project, path)) }
    end

    # The folders inside the project that the lockfile at +lockfile+, of
    # the Gemfile at +gemfile+, takes gems from. Raises Fledge::Error for
    # the project's own folder.
    private def gem_folders(gemfile, lockfile)
      Evaluation.at_project(gemfile) do
        parser = Bundler::LockfileParser.new(File.read(lockfile))
        parser.sources.filter_map do |source|
          next if source.is_a?(Bundler::Source::Git) || !source.is_a?(Bundler::Source::Path)

          folder = Pathname.new(source.options["path"].to_s).cleanpath.to_s
          if folder == "."
            names = parser.specs.select { |spec| spec.source == source }.map(&:name)
            raise Error, "#{@given}'s #{File.basename(lockfile)} takes #{names.join(', ')} from its project's own folder, which --from replaces. " \
              "Build this project with fledge build."
          end
          folder unless folder.start_with?("../", "/") || folder == ".."
        end
      end
    end

    # Refuses an app that +version+ of Fledge built for +platform+, unless
    # they are this Fledge and this computer's platform.
    private def check(version, platform)
      unless version == VERSION
        by = version ? "Fledge #{version}" : "an earlier Fledge"
        raise Error, "--from #{@given} was built by #{by}, and this is Fledge #{VERSION}. Build from an app this Fledge built."
      end
      return if platform == @platform.name

      raise Error, "--from #{@given} is an app for #{platform}, and this computer builds for #{@platform}. Build from an app for this computer."
    end

    # A built app's runtime and gems, as Fledge::Assembly takes an
    # unpacked runtime: its launchers, its tools, and what the new app
    # holds of it.
    class Tree # :nodoc:
      # The tree of +built_app+, whose launcher named +name+ is
      # <tt>launchers.call(name)</tt>, and whose tools folder is +tools+.
      def initialize(built_app, launchers:, tools:, app_names:)
        @built_app = built_app
        @launchers = launchers
        @tools = tools
        @app_names = app_names
      end

      # The launcher named +name+.
      def launcher(name)
        @launchers.call(name)
      end

      # The tools folder, or +nil+.
      attr_reader :tools

      # Copies the app's runtime and gems into +folder+, and returns their
      # entries. An app is built from one on its own system alone, so the
      # disk says their modes and links.
      def move_into(folder)
        @built_app.copy_into(folder, @app_names)
        on_disk(folder)
      end

      # The entry of the launcher named +name+, with the mode the disk
      # gives it.
      def launcher_entry(name)
        path = launcher(name)
        Entry.new(path: File.basename(path), type: :file, mode: File.stat(path).mode & 0o7777)
      end

      # The entries of the tools folder, by their paths from the folder
      # that holds it.
      def tool_entries
        folder = tools
        folder ? on_disk(folder).map { |entry| entry.with(path: "#{Assembly::TOOLS}/#{entry.path}") } : []
      end

      private def on_disk(folder)
        Archive::Members.new(folder, known: nil).to_a.drop(1).map do |member|
          Entry.new(path: member.name.split("/", 2).last.to_s, type: member.type, mode: member.mode, link: member.link)
        end
      end
    end
  end
end

require_relative "built_app/kept_ruby"
