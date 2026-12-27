# frozen_string_literal: true

require_relative "binary"
require_relative "compiled_gem"
require_relative "error"
require_relative "git_package"
require_relative "hidden_folders"
require_relative "path_package"
require_relative "platform"
require_relative "native_build/msys2"
require_relative "native_build/gcc_runtime"
require_relative "native_build/toolchain"
require_relative "native_build/built_files"
require_relative "native_build/floors"
require_relative "native_build/runtime_ruby"
require_relative "native_build/skipped"
require_relative "native_build/sought"

module Fledge
  # Compiles an app's native gems for a desktop platform, against the
  # runtime's own Ruby.
  #
  # A gem that publishes only its source, or that comes from git, has an
  # extension to compile before it can load. The compiled file must suit
  # the Ruby that loads it, which in a built app is the runtime's, not the
  # developer's: its headers, its RbConfig, its ABI.
  #
  # This class unpacks the runtime, which holds Ruby's headers and the
  # library mkmf links against, into the build's work folder,
  # and runs the runtime's own Ruby, with none of the developer's Ruby settings, to install each
  # gem as RubyGems installs one (Gem::Installer, with the options
  # <tt>bundle config build.NAME</tt> gives) into a gem folder of its own,
  # after the gems it depends on, which its extconf.rb may require; a git
  # gem's extensions are built in its checkout into Bundler's own
  # extensions folder, as Bundler builds them. The compiler is the
  # developer's: Xcode's command line tools on macOS (with the runtime's
  # oldest macOS as the deployment target), the C compiler on Linux, whose
  # glibc the files then need,
  # MSYS2's UCRT64 toolchain on Windows, found as RubyInstaller finds it
  # for <tt>gem install</tt>, and cargo for a Rust extension. Then it
  # returns each compiled gem as a Fledge::CompiledGem, with anything it
  # compiled that needs a newer macOS than the runtime's oldest as a
  # problem, and a newer glibc as a warning (NativeBuild::Floors).
  #
  # Given a NativeBuild::CrossRuby, it compiles them for another platform
  # than the one Fledge runs on, with that platform's compilers.
  #
  # Use it in <tt>fledge build</tt>.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   build = Fledge::NativeBuild.new(platform: Fledge::Platform.local, runtimes: Fledge::Runtimes.new, work: Dir.mktmpdir, log: $stderr)
  #   build.call({ redcarpet => Fledge::GemPackage.new("redcarpet-3.6.1.gem") }, build_args: {})
  #   # => {redcarpet => #<Fledge::CompiledGem ...>}
  #--
  # SPDX-SnippetEnd
  #++
  class NativeBuild
    # The environment variables of the developer's own Ruby, which must not
    # reach the runtime's Ruby: those the launcher hides from an app's boot
    # (runtime/launcher/scrub.c).
    SCRUBBED = /\A(?:RUBY|GEM_|BUNDLE_|BUNDLER_)|\A(?:GEMRC|RI_FORCE_PATH_FOR_DLL)\z/i

    # The file of NativeBuild::Msys2, which SCRIPT begins with.
    MSYS2 = File.join(File.dirname(__FILE__), "native_build", "msys2.rb")

    # The file of NativeBuild::GccRuntime, which SCRIPT has next.
    GCC_RUNTIME = File.join(File.dirname(__FILE__), "native_build", "gcc_runtime.rb")

    # The file of NativeBuild::Toolchain, which SCRIPT has next.
    TOOLCHAIN = File.join(File.dirname(__FILE__), "native_build", "toolchain.rb")

    # What the runtime's Ruby runs, given the path of a plan: install each
    # gem as Gem::Installer#install does, or for a git gem build its
    # extensions where Bundler keeps them (Bundler::Source::Git, whose
    # extension folder Bundler's Gem::Specification#extension_dir names
    # [scope, folder].uniq.join("-")), then write where each went. A gem
    # from git or a folder that another gem needs also goes where RubyGems
    # looks for one, since the extconf.rb that requires it runs without
    # Bundler, which would find it in its folder. A gem
    # whose extension fails to build prints RubyGems' own message, which
    # holds the build's output, as <tt>gem install</tt> does, and no
    # backtrace, and its name goes in the result, for the error Fledge
    # raises. On Windows, it first puts MSYS2's tools on PATH as RubyInstaller's own
    # operating_system.rb does before it installs a gem with extensions
    # (NativeBuild::Msys2, which needs no RubyInstaller in the runtime), and
    # on Windows and musl Linux it puts GCC's static runtime where the
    # gems' links find it (NativeBuild::GccRuntime). When a build fails, or
    # no MSYS2 is found, the result says which of the C compiler and make
    # don't run (NativeBuild::Toolchain). It begins with those modules'
    # source, which MSYS2, GCC_RUNTIME, and TOOLCHAIN name.
    SCRIPT = File.read(MSYS2) + File.read(GCC_RUNTIME) + File.read(TOOLCHAIN) + <<~RUBY
      require "json"
      require "rubygems/installer"
      require "rubygems/ext"
      plan = JSON.parse(File.read(ARGV.fetch(0)))
      home = plan.fetch("home")
      missing = lambda do
        Fledge::NativeBuild::Toolchain.missing(compiler: RbConfig::CONFIG.fetch("CC"), make: ENV["MAKE"] || ENV["make"] || "make")
      end
      cross = plan.fetch("cross")
      computer = CROSS_COMPILING || RUBY_PLATFORM
      if computer.end_with?("-mingw-ucrt")
        begin
          tools = ENV["PATH"].to_s.split(File::PATH_SEPARATOR).first
          ENV.update(Fledge::NativeBuild::Msys2.environment(ENV.to_h, platform: computer, ruby_bin: RbConfig::CONFIG.fetch("bindir"),
            topdir: plan.fetch("developers_ruby")))
          if cross
            ENV.update("PATH" => [tools, ENV.fetch("PATH")].join(File::PATH_SEPARATOR), "PKG_CONFIG_PATH" => nil)
          else
            Fledge::NativeBuild::GccRuntime.copy(ENV.fetch("RI_DEVKIT"), platform: computer, lib: RbConfig::CONFIG.fetch("libdir"))
          end
        rescue RuntimeError => e
          warn e.message
          File.write(plan.fetch("result"), JSON.generate("missing" => missing.call))
          exit 1
        end
      elsif !cross && computer.end_with?("-linux-musl")
        lib = RbConfig::CONFIG.fetch("libdir")
        Fledge::NativeBuild::GccRuntime.copy_compilers(RbConfig::CONFIG.fetch("CXX", "g++").split, lib:)
        Fledge::NativeBuild::GccRuntime.write_unwinder(RbConfig::CONFIG.fetch("CC", "gcc").split, lib:)
        ENV["LIBRARY_PATH"] = Fledge::NativeBuild::GccRuntime.library_path(lib, ENV["LIBRARY_PATH"])
      end
      building = nil
      sought = File.join(home, "fledge-sought")
      ENV["FLEDGE_SOUGHT"] = sought if cross
      looked_for = -> { File.exist?(sought) ? File.readlines(sought, chomp: true) : [] }
      place = lambda do |folder, gem|
        name = gem.fetch("name")
        %w[gems specifications].each { |part| FileUtils.mkdir_p(File.join(home, part)) }
        FileUtils.cp_r(folder, File.join(home, "gems", name))
        File.binwrite(File.join(home, "specifications", "\#{name}.gemspec"), gem.fetch("specification"))
      end
      results = plan.fetch("jobs").map do |job|
        File.delete(sought) if File.exist?(sought)
        if job["gem"]
          installer = Gem::Installer.at(job.fetch("gem"), install_dir: home, bin_dir: File.join(home, "bin"), ignore_dependencies: true,
            document: [], build_args: job.fetch("build_args"), wrappers: true, env_shebang: false, force: true)
          building = installer.spec
          spec = installer.install
        elsif !job["extensions"]
          place.call(File.dirname(job.fetch("gemspec")), job.fetch("needed"))
          next
        else
          spec = Gem::Specification.load(job.fetch("gemspec"))
          building = spec
          spec.full_gem_path = File.dirname(job.fetch("gemspec"))
          extensions = File.join(home, "bundler", "gems", "extensions", Gem::Platform.local.to_s, Gem.extension_api_version)
          spec.extension_dir = File.join(extensions, [job.fetch("scope"), File.basename(spec.full_gem_path)].uniq.join("-"))
          Gem::Ext::Builder.new(spec, job.fetch("build_args")).build_extensions
          place.call(spec.full_gem_path, job["needed"]) if job["needed"]
        end
        { "gem_dir" => spec.full_gem_path, "extension_dir" => spec.extension_dir, "sought" => looked_for.call }
      rescue Gem::Ext::BuildError => e
        warn e.message unless cross
        File.write(plan.fetch("result"), JSON.generate("failed" => building.full_name, "name" => building.name, "missing" => missing.call,
          "output" => e.message.dup.force_encoding(Encoding::UTF_8).scrub, "sought" => looked_for.call))
        exit 1
      end
      File.write(plan.fetch("result"), JSON.generate(results))
    RUBY

    # The Fledge::CompiledGem of +package+, whose build with +build_args+ left
    # +built+ in the gem's folder and +extensions+ in its extensions folder,
    # +extension_dir+ (entries, with paths relative to each), judged for
    # +platform+ and its +floor+ (Fledge::LinuxFloor, or +nil+). +sought+ is
    # what a build for another platform than its computer's noted of the
    # libraries it looked for (Sought).
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::NativeBuild.compiled(gem, package, built:, extensions: [], extension_dir: "extensions/arm64-darwin-23/4.1.0/greet-1.0.0",
    #     build_args: [], platform:, floor: nil).warnings # => []
    #--
    # SPDX-SnippetEnd
    #++
    def self.compiled(gem, package, built:, extensions:, extension_dir:, build_args:, platform:, floor:, sought: [])
      loaded = BuiltFiles.loaded(built, package.spec.require_paths) + extensions
      warnings = Sought.new(sought).warnings(gem, platform, files: package.spec.files) + Floors.warnings(gem, loaded, platform, floor:) + Skipped.warnings(gem.to_s, package.spec.extensions, loaded)
      CompiledGem.new(package:, built:, extensions:, extension_dir:, build_args:, problems: Floors.problems(gem, loaded, platform), warnings:)
    end

    # The platform this build compiles for.
    attr_reader :platform

    # Creates the build.
    #
    # [platform] The Fledge::Platform to compile for: the one Fledge runs on,
    #            or that of +ruby+'s target.
    # [runtimes] The Fledge::Runtimes that finds the runtime.
    # [work] The build's own folder, which the caller removes.
    # [log] Where the compiler's output goes, such as <tt>$stderr</tt>.
    # [env] The environment to start from (default: +ENV+).
    # [hidden] The Fledge::HiddenFolders to take out of what the builds
    #          leave (default: none).
    # [ruby] The Ruby that compiles (default: the runtime's for +platform+,
    #        NativeBuild::RuntimeRuby).
    # [computer] The Fledge::Platform of the computer that compiles (default:
    #            the one Fledge runs on).
    def initialize(platform:, runtimes:, work:, log:, env: ENV, hidden: HiddenFolders.new([]), ruby: nil, computer: Platform.local)
      @platform = platform
      @computer = computer
      @hidden = hidden
      @floor = runtimes.linux_floor(platform)
      @log = log
      @ruby = ruby || RuntimeRuby.new(platform:, runtimes:, work: File.join(work, "native-#{platform}"), log:, env:)
    end

    # Compiles each of +packages+ (Fledge::GemPackage, Fledge::GitPackage, or
    # Fledge::PathPackage, by gem) with an extension, and returns +packages+ with each compiled
    # one as a Fledge::CompiledGem. +build_args+ holds each gem's build
    # options by its name, and +only+ the gems whose result is wanted
    # (default: every one), which may need others compiled first. Raises Fledge::Error when a gem does not
    # compile, saying which; the compiler's output is in the log.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   build.call(packages, build_args: { "nokogiri" => ["--use-system-libraries"] }).values.grep(Fledge::CompiledGem).size # => 1
    #--
    # SPDX-SnippetEnd
    #++
    def call(packages, build_args:, only: packages.keys)
      wanted = packages.select { |gem, package| package.extensions? && only.include?(gem) }
      return packages if wanted.empty?

      @ruby.check
      order = install_order(packages, wanted)
      needed = order.flat_map { |gem| packages.fetch(gem).spec.dependencies.map(&:name) }
      jobs = order.map { |gem| job(gem, packages.fetch(gem), build_args.fetch(gem.name, []), needed: needed.include?(gem.name)) }
      @log.puts "Compiling #{wanted.keys.join(', ')} for #{@platform} with #{@ruby.name}"
      results = @ruby.run(jobs.map { |job| job[2] })
      compiled = {} # : Hash[locked_gem, CompiledGem]
      jobs.zip(results).each do |(gem, package, _, args), result|
        compiled[gem] = compiled_gem(gem, package, args, result.to_h) if wanted.key?(gem)
      end
      packages.to_h { |gem, package| [gem, compiled.fetch(gem, package)] }
    end

    # The gems to install for the build, each after the gems it depends on:
    # every gem with an extension, and the gems that any
    # of them needs, which its extconf.rb may require (rb_sys, or
    # mini_portile2). A gem with an extension also needs the development
    # dependencies the lockfile locks, which gem install --development
    # installs first and which its extconf.rb may activate (Lota's activates
    # Rice, whose headers it compiles against).
    private def install_order(packages, wanted)
      by_name = packages.keys.to_h { |gem| [gem.name, gem] }
      order = [] # : Array[locked_gem]
      seen = [] # : Array[locked_gem]
      visit = lambda do |gem|
        next if seen.include?(gem)

        seen << gem
        spec = packages.fetch(gem).spec
        needs = wanted.key?(gem) ? spec.dependencies : spec.runtime_dependencies
        needs.each { |dependency| by_name[dependency.name]&.then { |needed| visit.call(needed) } }
        order << gem
      end
      wanted.each_key { |gem| visit.call(gem) }
      order
    end

    # [gem, package, the plan's job for it, its build options]. +needed+ is
    # whether another gem of the build depends on it.
    private def job(gem, package, args, needed:)
      planned = case package
      when GemPackage then { "gem" => package.path }
      when GitPackage, PathPackage then folder_job(package, needed:)
      else raise Error, "#{gem} is neither a gem from a gem server nor one from git"
      end
      [gem, package, planned.merge("build_args" => args), args]
    end

    # The plan's job for a gem from git or a folder, in a copy of its
    # folder. The gems of one repository share a copy.
    private def folder_job(package, needed:)
      checkout = File.join(home, "bundler", "gems", package.scope)
      package.copy_to(checkout) unless package.is_a?(GitPackage) && File.directory?(checkout)
      {
        "gemspec" => File.join(checkout, package.gemspec),
        "scope" => package.scope,
        "extensions" => package.extensions?,
        "needed" => (installed(package.spec) if needed),
      }
    end

    # The name and specification under which RubyGems finds the gem of
    # +spec+ once it is built, with nothing left to build.
    private def installed(spec)
      copy = spec.dup
      copy.extensions = []
      { "name" => spec.full_name, "specification" => copy.to_ruby }
    end

    # The gem folder the runtime's Ruby installs into.
    private def home
      @ruby.home
    end

    # +package+, compiled, with what its build wrote into the gem's folder
    # and its extensions folder.
    private def compiled_gem(gem, package, args, result)
      gem_dir = result.fetch("gem_dir").to_s
      extension_dir = result.fetch("extension_dir").to_s
      cross = @platform != @computer
      built = @hidden.hide_in(BuiltFiles.of(package, gem_dir, whole: gem.is_a?(PathGem) && gem.inside, cross:))
      extensions = @hidden.hide_in(BuiltFiles.shipping(files_in(extension_dir), cross:))
      if @computer.windows?
        built = BuiltFiles.executable(built)
        extensions = BuiltFiles.executable(extensions)
      end
      NativeBuild.compiled(gem, package, built:, extensions:, extension_dir: relative_to_home(extension_dir), build_args: args, platform:, floor: @floor,
        sought: [*result["sought"]])
    end

    # The entries under +folder+, with paths relative to it.
    private def files_in(folder)
      File.directory?(folder) ? Entry.walk(folder) : []
    end

    private def relative_to_home(path)
      File.expand_path(path).delete_prefix("#{File.expand_path(home)}/")
    end
  end
end
