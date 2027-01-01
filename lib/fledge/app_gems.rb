# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require_relative "app_around"
require_relative "app_gems/whole_apps"
require_relative "binary"
require_relative "shipped_libraries"
require_relative "shipped_libraries/app_files"
require_relative "entry"
require_relative "error"
require_relative "gem_dependencies"
require_relative "gem_executables"
require_relative "gem_folder"
require_relative "gem_package"
require_relative "git_checkout"
require_relative "git_package"
require_relative "ignored_files"
require_relative "linkage"
require_relative "mobile_extensions"
require_relative "mobile_platform"
require_relative "native_build"
require_relative "path_gem"
require_relative "path_package"
require_relative "project_files"
require_relative "run_paths"
require_relative "vendored_gems"
require_relative "visual_c_runtime"

module Fledge
  # The gems one platform's build of an app adds to its runtime.
  #
  # An app's gems are its developer's choice, and so are their licenses:
  # Fledge ships whatever the app's Gemfile.lock locks, under whatever
  # license, and takes no position on it. What
  # it does check is whether each gem will run where the app goes, since
  # a person who runs the app must never meet an error that names a gem.
  #
  # This class takes the gems Fledge::Bundle locks for a platform, leaves
  # out those the runtime already has at the same version, fetches the
  # rest (Fledge::GemFetcher for a gem server's, Fledge::GitCheckout for
  # git's), and compiles those with an extension still to compile for a
  # desktop, whose platform is the one Fledge runs on
  # (Fledge::NativeBuild); a phone's extensions are compiled for its
  # project (Fledge::MobileExtensions), which refuses only one it does
  # not compile there. Then it checks that each one runs on the
  # platform's runtime: its <tt>required_ruby_version</tt>, what its
  # compiled files need (Fledge::Linkage), and, for what Fledge compiled,
  # the oldest macOS or glibc it needs. It names every problem at once,
  # then raises, so one build shows them all. Otherwise it returns the
  # entries that install each gem, each with its own files, license files
  # among them, where RubyGems or Bundler would put them, except a
  # RubyGems plugin loader the runtime already has for a gem of that
  # name at another version (rdoc, which irb asks for): the runtime's
  # stays, and the build does not fail on the clash.
  #
  # Use it once per target in <tt>fledge build</tt>.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   gems = Fledge::AppGems.new(app:, bundle: Fledge::Bundle.new(app), fetcher:, checkouts:, compiler:)
  #   entries = gems.for(Fledge::Platform.find("x86_64-linux"), runtime: Fledge::RuntimeContents.read(archive))
  #   entries.map(&:path).grep(/sqlite3_native/) # => ["lib/ruby/gems/4.1.0+5/gems/sqlite3-2.10.2/lib/sqlite3/sqlite3_native.so"]
  #--
  # SPDX-SnippetEnd
  #++
  class AppGems
    # The llvm-readobj a Windows runtime keeps in its tools folder.

    # The folder of the built app that holds the project's files.
    PROJECT = "app/"

    # Creates the planner.
    #
    # [app] The Fledge::App.
    # [bundle] Its Fledge::Bundle.
    # [fetcher] The Fledge::GemFetcher that finds each gem's file.
    # [checkouts] The Fledge::GitCheckout that fetches each git gem, or what
    #             takes its place (Fledge::AppAround::Checkouts).
    # [compiler] The Fledge::NativeBuild that compiles gems for the
    #            platform Fledge runs on, which is the one it builds for.
    # [system32] On Windows, the folder a Windows app copies Microsoft's
    #            Visual C++ runtime from when its project asks for
    #            <tt>accept-additional-license-obligations { visual-c-runtime }</tt>
    #            (Fledge::VisualCRuntime.system32).
    # [project] The Fledge::ProjectFiles that says what of the project
    #           ships, its gems' folders with it.
    # [kept] The VendoredGems::Phone that holds the project's gems compiled
    #        for the phone (default: none).
    # [around] The Fledge::AppAround whose libraries and DLLs the app ships
    #          before the computer's, when its project asks for them (default:
    #          none).
    def initialize(app:, bundle:, fetcher:, checkouts:, compiler:, system32: VisualCRuntime.system32(ENV), project: ProjectFiles.new(app), disk: Disk.new, kept: VendoredGems::Phone::None.new, around: AppAround::None.new)
      @app = app
      @project = project
      @needs = [] # : Array[String]
      @notes = [] # : Array[String]
      @bundle = bundle
      @fetcher = fetcher
      @checkouts = checkouts
      @compiler = compiler
      @kept = kept
      @around = around
      @disk = disk
      @system32 = system32
      @project_entries = [] # : Array[Entry]
      @replacing = Set.new # : Set[String]
      @desktop = true
      @bundler = nil # : String?
      @visual_c_entries = [] # : Array[Entry]
      @shipped_dlls = {} # : Hash[String, String]
      @visual_c_runtime = [] # : Array[String]
      @warnings = [] # : Array[String]
      @refused = [] # : Array[String]
      @gem_folders = {} # : Hash[String, String]
      @project_folders = {} # : Hash[PathGem, GemFolder]
      @libraries = {} # : Hash[locked_gem, Array[String]]
      @packages = {} # : Hash[locked_gem, uncompiled]
      @run_paths = RunPaths.new(os: Platform.local.os)
      @manifests = nil # : VendoredGems::Manifests?
      @beside = {} # : Hash[locked_gem, package]
    end

    # What the app's +app+ folder holds in place of the project's own
    # files: Fledge::Bundle#app_files, with Bundler's
    # <tt>force_ruby_platform</tt> when +force_ruby_platform+ is true, as
    # for a phone; and the files #for compiled for the project's own path
    # gems, which replace the ones the developer compiled for their Ruby, so
    # ask after #for.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   gems.app_files.keys # => [".bundle/config", "my_cool_app.gemspec"]
    #--
    # SPDX-SnippetEnd
    #++
    def app_files(force_ruby_platform: false)
      @bundle.app_files(force_ruby_platform:).merge(project_files_of { |path| !@replacing.include?(path) })
    end

    # The contents that replace the project's own files of a gem inside the
    # project, by path in the project, for the files the project's copy
    # ships anyway (Assembly.app_entries): its compiled files with the run
    # paths of other computers taken out. They add no file to the app.
    # Ask after #for.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   gems.replacements.keys # => ["gems/greeter/lib/greeter.so"]
    #--
    # SPDX-SnippetEnd
    #++
    def replacements
      project_files_of { |path| @replacing.include?(path) }
    end

    private def project_files_of
      @project_entries.filter_map do |entry|
        path = entry.path.delete_prefix(PROJECT)
        [path, entry.content.to_s] if yield(path)
      end.to_h
    end

    # The entries, with paths relative to the built folder, that install
    # the gems +platform+'s build adds to the runtime +runtime+ (its
    # Fledge::RuntimeContents). Raises Fledge::Error naming every gem that
    # would not run there, and why. Before it compiles any, it gives the
    # block a warning for each that holds a whole app
    # (Fledge::AppGems::WholeApps).
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   gems.for(Fledge::Platform.find("x64-mingw-ucrt"), runtime: contents).first.path
    #   # => "ruby/lib/ruby/gems/4.1.0+5/gems/concurrent-ruby-1.3.8"
    #--
    # SPDX-SnippetEnd
    #++
    def for(platform, runtime:, &warn)
      @desktop = !platform.is_a?(MobilePlatform)
      @run_paths = RunPaths.new(os: platform.os) unless platform.is_a?(MobilePlatform)
      @packages = packages_for(platform, runtime)
      WholeApps.new(@packages, app: @app.name) { |name| @bundle.dependents(name) }.warnings.each(&warn) if warn
      packages = @packages # : Hash[locked_gem, package]
      stubs = [] # : Array[Entry]
      problems = case platform
      when MobilePlatform
        stubs = phone_executables(packages, runtime, platform)
        mobile_problems(packages, platform, runtime)
      else
        packages = compile(packages)
        @warnings = packages.flat_map { |gem, package| warnings_for(gem, package, platform) }
        stubs = executables(packages, runtime, windows: platform.windows?)
        desktop_problems(packages, platform, runtime)
      end
      if platform.is_a?(MobilePlatform)
        @gem_folders = packages.to_h { |gem, package| [package.installed_path(runtime.gem_dir), gem.to_s] }
        packages = mark_extensions(packages, platform, runtime)
      end
      entries = [*packages.flat_map { |gem, package| entries_for(gem, package, runtime.gem_dir) }, *stubs, *@visual_c_entries]
      entries = entries.uniq(&:path).reject { |entry| runtime.plugins.include?(entry.path) }
      originals = [*entries, *@project_entries]
      shipped = platform.is_a?(MobilePlatform) ? originals : @run_paths.relative(originals)
      shipping = shipping(platform, runtime, shipped, originals)
      problems += [*shipping.problems, *unused_of(shipping)] if shipping
      unless problems.empty?
        raise GemError.new("#{@app.name} can't ship for #{platform}:\n#{problems.map { |problem| "  #{problem}" }.join("\n")}", gems: @refused)
      end

      held = @project_entries.to_set(&:path)
      @project_entries, entries = (shipping ? shipping.entries(@app.name) : shipped).partition { |entry| held.include?(entry.path) }
      @manifests = manifests_of(packages, platform, runtime, [*entries, *@project_entries].map(&:path)) unless platform.is_a?(MobilePlatform)
      entries
    end

    # The packages, by gem, of what the app gets beside +runtime+'s gems: each
    # gem that the lockfile locks for +platform+ and the runtime lacks, the
    # Bundler it names (#locked_bundler), and the project's gems that hold a
    # compiled file (#compiled_project_gems).
    private def packages_for(platform, runtime)
      running = runtime.gems.filter_map { |name| name[/\Abundler-(\d[^-]*)\z/, 1] }.first.to_s
      bundler = locked_bundler(runtime, running)
      @bundler = bundler&.version
      locked = @bundle.gems_for(platform, ruby_version: runtime.ruby_version, patchlevel: runtime.patchlevel, bundler: @bundler || running,
        arch: runtime.arch) { |gem| required_ruby(gem) }
        .reject { |gem| !gem.is_a?(PathGem) && runtime.gems.include?(gem.full_name) }
      locked << bundler if bundler
      locked.to_h { |gem| [gem, package_for(gem)] }.merge(compiled_project_gems(locked, platform))
    end

    # What says where the app has the files that #for compiled, for a Fledge
    # in the app (VendoredGems::Manifests): +nil+ before #for, and for a phone.
    attr_reader :manifests

    # The entries of the <tt>.gem</tt> files of the gems that #for took from a
    # gem server, in the app's gem folder +gem_dir+, for an app that makes
    # others: the Fledge in it takes them from there, and so can its program.
    def gem_files(gem_dir)
      @packages.values.filter_map { |package| package.gem_file(gem_dir) if package.is_a?(GemPackage) }
    end

    # The manifests of the compiled gems among +packages+, whose app has files
    # at +paths+.
    private def manifests_of(packages, platform, runtime, paths)
      args = packages.keys.to_h { |gem| [gem.name, @bundle.build_args(gem.name)] }
      VendoredGems::Manifests.new(packages, beside: @beside, args:, platform:, gem_dir: runtime.gem_dir, paths:)
    end

    # Every gem #for took from the lockfile for the platform: empty before
    # it.
    def locked
      @packages.keys
    end

    # The path of the lockfile that locks them.
    def lockfile
      @bundle.lockfile
    end

    # The package of the gem named +name+, before any of it is compiled,
    # for a part of the build that reads the gem's files: one of those
    # #for added to the runtime, or a gem in a folder of the project, whose
    # files ship with the project's; or +nil+ when the app gets no such
    # gem. Ask after #for.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   gems.for(Fledge::MobilePlatform.find("android"), runtime: contents)
    #   gems.package("cool_views").spec.version.to_s # => "1.2.0"
    #--
    # SPDX-SnippetEnd
    #++
    def package(name)
      _, found = @packages.find { |gem, _| gem.name == name }
      return found if found

      gem = @bundle.project_gem(name)
      path_package(gem) if gem
    end

    # The files of the project that the compiled files of its path gems load
    # (Fledge::Linkage::GemBinaries#libraries), by their paths in it, which ship though
    # git ignores them: empty before #for.
    attr_reader :needs

    # What #for left out, a line for each: the Gemfile's groups the app
    # doesn't get (Fledge::Bundle#notes), and what git ignores of each
    # path gem from outside the project. Ask after #for.
    def notes
      @bundle.notes + @notes
    end

    # Where on this computer each of Microsoft's Visual C++ DLLs the
    # Windows app ships came from, by its file name in the app: empty
    # before #for, and when the project doesn't ship them.
    attr_reader :shipped_dlls

    # Where on this computer each library the macOS app ships came
    # from, by its file name in the app (Fledge::ShippedLibraries#sources):
    # empty before #for, and when the project lists none.
    def shipped_libraries
      @shipping&.sources || {}
    end

    # What the gems #for compiled need where the app goes that its
    # runtime does not, as sentences (Fledge::CompiledGem#warnings): a
    # newer glibc than the runtime's, which the app then needs. Empty
    # before #for.
    attr_reader :warnings

    # Each gem's folder in a phone's Ruby root, by its path there, and
    # what a message calls the gem (Fledge::LockedGem#to_s), for the
    # phone #for last shipped to: an Android project judges the compiled
    # files a gem keeps there (MobileProject::AndroidLinkage#zipped).
    # Empty before #for, and after it for a desktop.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   gems.for(Fledge::MobilePlatform.find("android"), runtime: contents)
    #   gems.gem_folders # => { "lib/ruby/gems/4.1.0+5/gems/drawn-1.0.0" => "drawn 1.0.0" }
    #--
    # SPDX-SnippetEnd
    #++
    attr_reader :gem_folders

    # The version of the Bundler #for added to the runtime, which the app
    # runs with in place of the runtime's own, as <tt>bundle exec</tt>
    # runs the Bundler its lockfile names (Fledge::Bundle#bundler_for), or
    # +nil+ when it runs the runtime's own: +nil+ before #for.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   # Gemfile.lock: BUNDLED WITH 4.0.19, and the runtime's Bundler is 4.0.20
    #   gems.for(Fledge::Platform.find("x86_64-linux"), runtime: contents)
    #   gems.bundler # => "4.0.19"
    #--
    # SPDX-SnippetEnd
    #++
    attr_reader :bundler

    # The DLLs of Microsoft's Visual C++ runtime the gems #for shipped
    # need, by their lowercase names, when the project says the computer
    # the app goes to has them (<tt>windows { visual-c-runtime central
    # }</tt>, Config::Windows), which the launcher looks for in System32
    # before Ruby starts; empty for <tt>local</tt>, whose copies the app
    # carries, for gems that need none, and before #for.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   # fledge.kdl: windows { visual-c-runtime central }, and LibUI's DLL
    #   gems.for(Fledge::Platform.find("x64-mingw-ucrt"), runtime: contents)
    #   gems.visual_c_runtime # => ["msvcp140.dll", "vcruntime140.dll", "vcruntime140_1.dll"]
    #--
    # SPDX-SnippetEnd
    #++
    attr_reader :visual_c_runtime

    # The Bundler the lockfile names in place of +runtime+'s own, version
    # +running+, as a Fledge::LockedGem, or +nil+ for the runtime's, or
    # for a runtime with no Bundler at all (+running+ empty).
    private def locked_bundler(runtime, running)
      return nil if running.empty?

      @bundle.bundler_for(running, ruby_version: runtime.ruby_version) { |gem| required_ruby(gem) }
    end

    # The executables of the gems in +packages+, as the app's RubyGems
    # writes them (Fledge::GemExecutables), in the runtime's bin folder,
    # where it keeps its own gems': all but a program the runtime already
    # has under that name, whose wrapper finds whichever version of its gem
    # the app's Bundler activates.
    private def executables(packages, runtime, windows:)
      GemExecutables.new(bin_dir: runtime.bin_dir, windows:).entries(packages.values)
        .reject { |entry| runtime.binaries.include?(entry.path) }
    end

    # The executables of the gems in +packages+ for an app on the phone
    # +platform+: on Android, those of #executables. Android runs none of
    # them as a script: the app's Ruby reads each where it reads
    # <tt>bin/NAME</tt>, a link to its ruby program. iOS lets no app run a
    # program, so there are none.
    private def phone_executables(packages, runtime, platform)
      (platform.name == "android") ? executables(packages, runtime, windows: false) : []
    end

    # The entries that install +gem+ (as +package+, compiled or not) in a
    # built app whose runtime's gem folder is +gem_dir+. A path gem is not
    # installed in the gem folder: Bundler loads it from the folder the
    # lockfile names, in the app, so one outside the project ships in
    # Bundler's place for a copy of it, and one inside has what was
    # compiled for it noted as files that replace the project's own, and the
    # libraries its compiled files load noted as files the app needs.
    private def entries_for(gem, package, gem_dir)
      path = package.is_a?(CompiledGem) ? package.package : package
      unless gem.is_a?(PathGem) && path.is_a?(PathPackage)
        return without_copies(gem, path, package.installed_path(gem_dir), package.entries(gem_dir))
      end

      built = package.is_a?(CompiledGem) ? package.built : [] # : Array[Entry]
      unless gem.inside
        note(gem, path.ignored_names)
        return without_copies(gem, path, path.installed_path(gem_dir), path.app_entries(built))
      end

      libraries = path.library_entries(@libraries.fetch(gem, [])).reject { |entry| entry.type == :directory }
      @needs.concat(libraries.map { |entry| gem.in_project(entry.path) })
      added, replacing = project_files(gem, path, built, libraries)
      @replacing.merge(replacing.keys)
      @project_entries.concat(replacing.merge(added).map { |path, content| Entry.file("#{PROJECT}#{path}", content) })
      []
    end

    # The files of the folder of +gem+, a gem inside the project, that the
    # app ships with other bytes than the project's copy has, by path in
    # the project, as two hashes. The first holds what the app ships
    # whether the project's copy has it or not: the files its build wrote
    # (+built+, entries by path in the gem's folder) and the +libraries+
    # its compiled files load (entries). The second holds the compiled
    # files that the folder holds, which the project's copy ships as the
    # developer has them unless Assembly replaces them: they must change
    # only what the project's rules (Fledge::ProjectFiles) let ship, so
    # they add no file.
    private def project_files(gem, package, built, libraries)
      folder = @desktop ? package.compiled_files { |head| @run_paths.loaded?(head) } : {} # : Hash[String, String]
      files = libraries.select { |entry| entry.type == :file }.to_h { |entry| [entry.path, entry.content.to_s] }
      added = files.transform_keys { |path| gem.in_project(path) }.merge(package.app_files(built))
      [added, folder.transform_keys { |path| gem.in_project(path) }.except(*added.keys)]
    end

    # Notes what git ignores of +gem+'s folder that the app doesn't get.
    private def note(gem, ignored)
      return if ignored.empty?

      @notes << "Leaving out of #{gem} what git ignores: #{ProjectFiles::Note.listed(ignored)}. If the gem needs one, list it in its gemspec's " \
        "files. What its compiled files load ships already"
    end

    # +entries+, the entries that install +gem+ (as +package+) at
    # +installed+, with the libraries from a git or path gem's folder that
    # its compiled files load (#library_entries), and without the copies
    # of them elsewhere in the folder (GitPackage#copies,
    # PathPackage#copies), which nothing loads.
    private def without_copies(gem, package, installed, entries)
      return entries unless package.is_a?(GitPackage) || package.is_a?(PathPackage)

      copies = package.copies(@libraries.fetch(gem, [])).to_set { |path| "#{installed}/#{path}" }
      [*entries.reject { |entry| copies.include?(entry.path) }, *library_entries(gem, package, installed)]
    end

    # The libraries in a git or path gem's folder that its compiled files
    # load (Linkage::GemBinaries#libraries), which its gemspec does not list, as
    # entries in the app's copy of the folder, which is at +installed+.
    private def library_entries(gem, package, installed)
      package.library_entries(@libraries.fetch(gem, [])).map { |entry| entry.with(path: "#{installed}/#{entry.path}") }
    end

    # What +package+'s compiled files need where the app goes that the
    # runtime does not: for a gem Fledge compiled, what its build found
    # (Fledge::CompiledGem#warnings), and for any other, whose compiled
    # files arrived as they are, what NativeBuild::Floors.warnings reads
    # in them.
    private def warnings_for(gem, package, platform)
      return package.warnings if package.is_a?(CompiledGem)

      entries = shipped(package.gem_files).map { |path, content| Entry.file(path, content) }
      NativeBuild::Floors.warnings(gem, entries, platform, floor: platform.linux_floor(opt_in: @app.config.opt_in_components?), precompiled: true)
    end

    # What keeps each gem from running on a desktop +platform+'s runtime:
    # the Ruby it asks for, and what its compiled files for the
    # platform's processor need (Linkage); on Linux,
    # each library <tt>fledge.kdl</tt> lists as the distribution's that
    # none of them needs (Config::Linux); and on Windows, each DLL of the
    # Visual C++ runtime they need that the app is to carry and this
    # computer lacks (Fledge::VisualCRuntime), whose copies the app
    # carries in the folder of the DLLs Ruby's DLL needs, which the
    # launcher and the runtime's ruby.exe search for every DLL loaded
    # later.
    private def desktop_problems(packages, platform, runtime)
      way = @app.config.visual_c_runtime if platform.windows?
      linkage = Linkage.new(os: platform.libraries, cpu: platform.cpu, provided: runtime.libraries, system: @app.config.system_libraries(platform.libraries),
        visual_c_runtime: way, shipped: @app.config.shipped_libraries(platform.os))
      binaries = packages.to_h { |gem, package| [gem, binaries_of(gem, package, linkage)] }
      @libraries = binaries.transform_values(&:libraries)
      found = packages.flat_map do |gem, package|
        problems = linkage.problems(binaries.fetch(gem), dependency_binaries(gem, packages, binaries))
        refusals(gem, [*package.problems(ruby_version: runtime.ruby_version), *macos_problems(gem, package, platform), *problems])
      end
      @warnings += linkage.warnings
      redistributable = VisualCRuntime.new((way == "local") ? linkage.visual_c_libraries : [], folder: @system32, held: @around.dlls)
      @visual_c_entries = redistributable.entries(runtime.bin_dir)
      @shipped_dlls = redistributable.sources
      @visual_c_runtime = (way == "central") ? linkage.visual_c_libraries.map(&:downcase).sort : []
      [*found, *unused_of(linkage), *redistributable.problems]
    end

    # The compiled files of +gem+, as the app ships them, that its process
    # could load, as +linkage+ reads them.
    private def binaries_of(gem, package, linkage)
      files = package.gem_files
      linkage.read(gem.to_s, shipped(files), name: gem.name, beside: beside(package), removed: removed_from(files), compiled: package.is_a?(CompiledGem))
    end

    # Of +binaries+ (by gem), those of the gems that +gem+ depends on,
    # directly or through others, whose code its Ruby may have loaded before
    # its own.
    private def dependency_binaries(gem, packages, binaries)
      return [] if binaries.fetch(gem).files.empty?

      names = packages.fetch(gem).spec.runtime_dependencies.map(&:name)
      binaries.slice(*dependencies(names, packages).keys).values
    end

    # The problems of the files that +gem+ came with, and of the libraries
    # of its folder that the app carries (#beside), that need a newer macOS
    # than the app's. What its build compiled is judged as it was compiled
    # (NativeBuild.compiled), so it is not judged here again.
    private def macos_problems(gem, package, platform)
      found = beside(package)
      taken = @libraries.fetch(gem, []).to_h { |path| [path, found.fetch(path).call] }
      files = package.is_a?(CompiledGem) ? package.came_with(taken) : package.gem_files.merge(taken)
      NativeBuild::Floors.problems(gem, files.map { |path, content| Entry.file(path, content) }, platform, came_with: true)
    end

    # +files+ (bytes by path) as the app ships them: with the run paths of
    # other computers taken out (Fledge::RunPaths). Every file the app
    # ships, and every file the check of the gems' libraries reads, takes
    # its bytes from here, and the cleaner hands out the same bytes for
    # the same file, so the check judges what ships.
    private def shipped(files)
      @run_paths.clean(files)
    end

    # The run paths taken out of each of +files+ (by path), by path, for
    # those that lost any. Ask after #clean has seen them.
    private def removed_from(files)
      files.transform_values { |content| @run_paths.removed(content) }.reject { |_, taken| taken.empty? }
    end

    # The files of a git or path gem's folder beyond those Linkage judges,
    # which a compiled file of the gem may load (Linkage#read): the
    # folder's files, and what the gem's build wrote there, each as a proc
    # that reads its bytes. The app carries those a judged file loads. A
    # gem from a gem server has only what Linkage judges.
    private def beside(package)
      base = package.is_a?(CompiledGem) ? package.package : package
      folder = {} # : Hash[String, ^() -> String]
      folder = base.folder_files if base.is_a?(GitPackage) || base.is_a?(PathPackage)
      built = package.is_a?(CompiledGem) ? package.built.select { |entry| entry.type == :file } : [] # : Array[Entry]
      folder.merge(built.to_h { |entry| [entry.path, -> { entry.content.to_s }] }).to_h do |path, read|
        [path, -> { shipped(path => read.call).fetch(path) }]
      end
    end

    # The app's files with what a macOS app ships from this computer,
    # for the libraries its project lists (Config#shipped_libraries),
    # planned over the gems' files as +entries+, which are +originals+ with
    # the folders of other computers taken out of their run paths, the
    # project's path gems' files among them (ShippedLibraries::AppFiles),
    # or +nil+ when it lists none, or the app is not for a Mac.
    private def shipping(platform, runtime, entries, originals)
      return nil if platform.is_a?(MobilePlatform)

      names = @app.config.shipped_libraries(platform.os)
      return nil if names.empty?

      @shipping = ShippedLibraries::AppFiles.new(names, entries:, originals:, platform:, provided: runtime.libraries,
        run_paths: @run_paths, held: @around.libraries)
    end

    # What keeps each gem from running on a phone: the Ruby it asks for,
    # and an extension Fledge does not compile there
    # (Fledge::MobileExtensions.problems) and the project doesn't keep
    # compiled.
    private def mobile_problems(packages, platform, runtime)
      kept = @kept.records(packages, build_args: packages.keys.to_h { |gem| [gem.name, @bundle.build_args(gem.name)] })
      packages.flat_map do |gem, package|
        uncompiled = kept.key?(gem) ? [] : MobileExtensions.problems(gem, package, platform, @compiler.platform, reason: @kept.reason(gem)) # : Array[String]
        refusals(gem, [*package.problems(ruby_version: runtime.ruby_version), *uncompiled])
      end
    end

    # +problems+, those of +gem+, noting that it has some.
    private def refusals(gem, problems)
      @refused << gem.name unless problems.empty?
      problems
    end

    # What +check+ says of the entries of fledge.kdl that no gem needs: nothing
    # while a gem is refused, since the build of it that the app can have may
    # need one of them.
    private def unused_of(check)
      @refused.empty? ? check.unused : []
    end

    # +packages+ with each gem from a server or git that has an extension
    # marked built, as RubyGems and Bundler mark one they compiled
    # (<tt>gem.build_complete</tt> in its extension folder, for each
    # platform of the phone's Ruby), so that neither ignores the gem for
    # its extensions not being built: the extension itself is a file of
    # the app (Fledge::MobileExtensions), not in that folder. A path gem is
    # not marked, as a desktop's is not (#entries_for).
    private def mark_extensions(packages, platform, runtime)
      @extension_packages = packages.select { |_, package| package.extensions? }
      @extension_dependencies = dependencies(@extension_packages.values.flat_map { |package| package.spec.runtime_dependencies.map(&:name) }, packages)
      api = runtime.extension_api
      packages.to_h do |gem, package|
        root, folder = extension_folder(package, api)
        next [gem, package] unless package.extensions? && root && !package.is_a?(CompiledGem)

        marks = platform.gem_platforms.flat_map { |name| extension_marks(format(folder.to_s, name)) }
        [gem, CompiledGem.new(package:, built: [], extensions: marks, extension_dir: root, build_args: [], problems: [])]
      end
    end

    # Where RubyGems (for a gem from a server) and Bundler (for one from
    # git) keep a built gem's extensions: the folder below the gem folder
    # that holds them all, and the path below it with a <tt>%s</tt> for
    # the platform; neither for a path gem.
    private def extension_folder(package, api)
      case package
      when GemPackage then ["extensions", "%s/#{api}/#{package.spec.full_name}"]
      when GitPackage then ["bundler/gems/extensions", "%s/#{api}/#{package.scope}"]
      end
    end

    # The entries below the extension folder for +path+: each of its
    # folders, and the empty file that marks it built.
    private def extension_marks(path)
      parts = path.split("/")
      [*(1..(parts.size)).map { |count| Entry.directory(parts.first(count).join("/")) }, Entry.file("#{path}/gem.build_complete", "")]
    end

    # The gems with an extension that a phone's project command compiles,
    # as #for found them, by gem, for Fledge::MobileExtensions to compile:
    # empty before #for, and for a desktop.
    def extension_packages
      @extension_packages ||= {} # : Hash[locked_gem, package]
    end

    # The gems the gems of #extension_packages depend on, at any depth,
    # by gem, as #for found them: those whose code an extconf.rb may
    # require, as one that writes a Rust extension's Makefile requires
    # rb_sys. Empty before #for, and for a desktop.
    def extension_dependencies
      @extension_dependencies ||= {} # : Hash[locked_gem, package]
    end

    # The build options the app's Bundler settings give each of the
    # gems of #extension_packages, by gem name.
    def extension_build_args
      extension_packages.keys.to_h { |gem| [gem.name, @bundle.build_args(gem.name)] }
    end

    # The Ruby versions +gem+'s build admits, from its <tt>.gem</tt>, as
    # Bundler reads them from its source to choose between a gem's builds
    # (Fledge::Bundle#gems_for).
    private def required_ruby(gem)
      Gem::Package.new(@fetcher.fetch(gem)).spec.required_ruby_version
    end

    private def package_for(gem)
      case gem
      when LockedGem then GemPackage.new(@fetcher.fetch(gem), sha256: gem.sha256)
      when PathGem then path_package(gem)
      else GitPackage.new(gem, @checkouts.checkout(gem), disk: @disk)
      end
    end

    # The path gem +gem+'s folder. The project's rules say what git keeps
    # out of one inside the project, and git, asked in the folder, of any
    # other.
    private def path_package(gem)
      return PathPackage.new(gem, left_out: left_out_of(gem), files: project_folder(gem)) if gem.inside

      ignored = IgnoredFiles.new(gem.folder).ask
      PathPackage.new(gem, left_out: -> (path) { ignored.holder(path) }, files: GemFolder.new(gem.folder, disk: @disk))
    end

    # The folder of +gem+, a path gem inside the project, as the project's
    # rules (Fledge::ProjectFiles) leave it: without the folders the app
    # never has, so that nothing reads, cleans, or judges a file of one.
    private def project_folder(gem)
      @project_folders[gem] ||= GemFolder.new(gem.folder, leave_out: -> (path) { @project.never_ships?(gem.in_project(path)) }, disk: @disk)
    end

    # What git ignores in the folder of +gem+, a path gem inside the
    # project, as the project's rules have it.
    private def left_out_of(gem)
      -> (path) { @project.left_out(gem.in_project(path)) }
    end

    # The packages of the gems in folders of the project that hold a
    # compiled file the app ships (the project's copy has it, and its
    # system loads it), though they have no extension or executable that
    # gives Fledge something to build or write for them, such as a file
    # compiled into <tt>lib</tt>: such a gem goes through the same steps
    # as any other that has one. +locked+ are the gems #for has already;
    # a phone's gems are compiled for the phone, so it has none.
    private def compiled_project_gems(locked, platform)
      return {} if platform.is_a?(MobilePlatform)

      others = @bundle.project_gems - locked
      holding = others.select { |gem| project_folder(gem).compiled_files(left_out_of(gem)) { |head| @run_paths.loaded?(head) }.any? }
      holding.to_h { |gem| [gem, path_package(gem)] }
    end

    # The packages, with each one that has an extension compiled.
    private def compile(packages)
      uncompiled = packages.select { |_, package| package.extensions? }
      @beside = { **packages, **needed_in_project(packages) }
      @compiler.call(@beside, build_args: uncompiled.keys.to_h { |gem| [gem.name, @bundle.build_args(gem.name)] })
        .slice(*packages.keys)
    end

    # The gems that the extensions of +packages+ may require as they
    # compile, but that +packages+ lacks: those in folders of the project,
    # whose files ship with the project's.
    private def needed_in_project(packages)
      names = packages.values.select(&:extensions?).flat_map { |package| package.spec.dependencies.map(&:name) }
      dependencies(names, packages).except(*packages.keys)
    end

    # The packages of the gems called +names+ and of those they need, from
    # +packages+ or a folder of the project.
    private def dependencies(names, packages)
      GemDependencies.of(names, packages) { |name| @bundle.project_gem(name)&.then { |gem| [gem, path_package(gem)] } }
    end
  end
end
