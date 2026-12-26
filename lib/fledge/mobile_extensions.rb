# frozen_string_literal: true

require "fileutils"
require_relative "archive"
require_relative "command"
require_relative "entry"
require_relative "error"
require_relative "hidden_folders"
require_relative "mobile_extensions/built_for"
require_relative "mobile_extensions/extconf_build"
require_relative "mobile_extensions/ffi_library"
require_relative "mobile_extensions/foreign_library"
require_relative "mobile_extensions/host_gems"
require_relative "mobile_extensions/left_files"
require_relative "mobile_extensions/library"
require_relative "mobile_extensions/linking"
require_relative "mobile_extensions/ndk"
require_relative "mobile_extensions/rake_build"
require_relative "mobile_extensions/runner"
require_relative "mobile_extensions/sources"
require_relative "mobile_extensions/spaceless_names"
require_relative "mobile_extensions/targets"
require_relative "native_build/shell_scripts"
require_relative "xcode"

module Fledge
  # Compiles an app's gems' C, C++, and Rust extensions for a phone.
  #
  # Each extension is the file a desktop's build makes, which the app's
  # Ruby loads from the paths where a desktop has it (Library): Android
  # lets an app load a library its installer extracted, and iOS lets an
  # app load a dynamic library from a framework it carries
  # (Fledge::MobileProject::IOSLibraries). Ruby's own tool for compiling
  # an extension is mkmf, which an <tt>extconf.rb</tt> requires, and it
  # cross-compiles as it does inside Ruby's build: this class runs each
  # gem's <tt>extconf.rb</tt> with the runtime's Ruby for this computer
  # (the very Ruby Fledge's desktop runtime is), given the
  # <tt>rbconfig.rb</tt> of the phone's runtime and the compiler of this
  # computer's Xcode or Android NDK in place of the one that file
  # records, and then +make+, which links the shared object against the
  # phone's Ruby (SHARED_LINK). An <tt>extconf.rb</tt> that runs CMake
  # first finds the target's CMake toolchain file in
  # <tt>CMAKE_TOOLCHAIN_FILE</tt> (CMake). An <tt>extconf.rb</tt> that
  # writes rb-sys's Makefile instead has Cargo build the shared library
  # rb-sys makes on a desktop (Rust). A Rakefile runs as RubyGems runs
  # it (RakeBuild). Each <tt>extconf.rb</tt> finds the gems its gem
  # depends on, such as rb_sys, on its load path. On iOS, a static
  # library an <tt>extconf.rb</tt> links from outside its gem is a
  # framework of its own, which the app and the extension link
  # (ForeignLibrary).
  #
  # It compiles for every target of the phone, one after the other: the
  # device and the Simulator slices for iOS, which Xcode builds on a Mac;
  # arm64-v8a and x86_64 for Android, which the NDK builds on a Mac, on
  # x86-64 Linux, or on x64 Windows. It refuses an extension it cannot
  # compile, naming the gem and what to do (.problems).
  #
  # Use it once in <tt>fledge ios project</tt> and <tt>fledge android
  # project</tt>, for an app with a gem that has an extension.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   compiler = Fledge::MobileExtensions.new(platform:, packages: { gem => package }, build_args: {}, host:, runtimes:, work:,
  #     log: $stderr, gem_dir: "lib/ruby/gems/4.1.0+5")
  #   built = compiler.call(runtime_tree)
  #   built.targets.keys # => ["ios-arm64", "ios-arm64-simulator"]
  #--
  # SPDX-SnippetEnd
  #++
  class MobileExtensions
    # The environment variables of the developer's own toolchain that
    # must not reach a cross compile: those mkmf and make read, those
    # CMake reads besides (cmake-env-variables(7)) that would aim a CMake
    # build an extconf.rb runs at this computer, and those that have
    # pkg-config find this computer's libraries.
    FOREIGN = %w[
      CC
      CXX
      CPP
      CFLAGS
      CXXFLAGS
      CPPFLAGS
      LDFLAGS
      SDKROOT
      IPHONEOS_DEPLOYMENT_TARGET
      MACOSX_DEPLOYMENT_TARGET
      MAKEFLAGS
      CMAKE_OSX_ARCHITECTURES
      OBJC
      OBJCXX
      OBJCFLAGS
      OBJCXXFLAGS
      PKG_CONFIG_PATH
      PKG_CONFIG_SYSROOT_DIR
    ].freeze

    # What the runtime's Ruby loads before an <tt>extconf.rb</tt> or a
    # Rakefile runs. It loads the phone's <tt>rbconfig.rb</tt> and makes
    # the build a cross build: +CROSS_COMPILING+ names the phone's
    # architecture, so mkmf finds a value by compiling alone and refuses
    # +try_run+, where it would otherwise run the phone's program on this
    # computer. <tt>rbconfig.rb</tt> sets the constant to +nil+ unless it
    # is already set, and RubyGems has loaded that file before a
    # Rakefile's Ruby loads this, so the constant is set again.
    #
    # It puts the phone's tools in place of the ones <tt>rbconfig.rb</tt>
    # records (a build machine's paths), and, when +FLEDGE_RUBY+ names it,
    # this computer's Ruby in place of the phone's, which cannot run here,
    # so that a build that starts Ruby again (<tt>RbConfig.ruby</tt>,
    # mkmf's <tt>$(RUBY)</tt>) starts this one.
    #
    # The preprocessor is that compiler with -E, as <tt>rbconfig.rb</tt>
    # has it (<tt>$(CC) -E</tt>), but +CONFIG+ holds it with the build
    # machine's compiler already written in, so it is set again, or mkmf's
    # +egrep_cpp+ would start a program this computer lacks, and find
    # nothing.
    #
    # A Windows computer starts no shell script by its path, so it starts
    # one with sh (NativeBuild::ShellScripts).
    #
    # On a computer whose programs' names end in .exe, the phone's
    # +EXEEXT+ is that computer's (+FLEDGE_EXEEXT+), since mkmf's checks
    # link programs and Windows runs no other.
    #
    # And the folders of the computer that built the runtime taken out of
    # its flags and its configure options. That build gave Ruby's
    # configure its OpenSSL, libyaml, and libffi as
    # <tt>--with-NAME-dir</tt> options, and libffi's headers and library
    # in +CPPFLAGS+ and +LDFLAGS+ (<tt>tasks/runtime_builder/mobile.rb</tt>,
    # <tt>ios.rb</tt>, and <tt>android.rb</tt>), and <tt>rbconfig.rb</tt>
    # records them all; mkmf starts <tt>$CPPFLAGS</tt>, <tt>$LDFLAGS</tt>,
    # and <tt>$DLDFLAGS</tt> from them, compiles and links each of its
    # checks with them (+TRY_LINK+), and reads the options as the
    # extension's own, so <tt>dir_config("openssl")</tt> takes that
    # folder (<tt>lib/mkmf.rb</tt>, lines 110, 1895, 2778, and 2957 at
    # Ruby 4.1.0-preview1). On a computer where those folders still are,
    # as where the runtime was built, the ffi gem's
    # <tt>have_library("ffi")</tt> found the runtime's own libffi, which
    # the app's link, with no such folder, could not find
    # (<tt>unable to find library -lffi</tt>); everywhere else they name
    # nothing. A folder in the runtime itself is kept, and so are the
    # developer's own options for a gem, which reach mkmf as arguments.
    TOOLS = NativeBuild::ShellScripts::SOURCE + <<~'RUBY'
      require "rbconfig"
      require "shellwords"
      Object.send(:remove_const, :CROSS_COMPILING) if defined?(CROSS_COMPILING)
      CROSS_COMPILING = RbConfig::CONFIG["arch"]
      top = RbConfig::TOPDIR
      outside = ->(path) { path.start_with?("/") && !(top && path.start_with?("#{top}/")) }
      [RbConfig::CONFIG, RbConfig::MAKEFILE_CONFIG].each do |config|
        %w[CPPFLAGS CFLAGS CXXFLAGS LDFLAGS DLDFLAGS].each do |key|
          next unless config[key]

          config[key] = config[key].gsub(/(?<=\A|\s)-(?:I|L|F|isystem)\s*(\/\S*)\s*/) { |flag| outside[$1] ? "" : flag }
        end
        config["configure_args"] = config["configure_args"].to_s.shellsplit.reject do |arg|
          name, value = arg.split("=", 2)
          value && name.match?(/\A--with-[\w-]+-(?:dir|include|lib)\z/) && outside[value]
        end.shelljoin
      end
      {
        "CC" => "FLEDGE_CC", "CXX" => "FLEDGE_CXX", "AR" => "FLEDGE_AR", "RANLIB" => "FLEDGE_RANLIB", "EXEEXT" => "FLEDGE_EXEEXT",
        "rubyhdrdir" => "FLEDGE_HEADERS", "rubyarchhdrdir" => "FLEDGE_HEADERS",
        "LIBRUBYARG" => "FLEDGE_LIBRUBYARG", "LIBRUBYARG_STATIC" => "FLEDGE_LIBRUBYARG",
      }.each do |key, name|
        next unless ENV.key?(name)

        [RbConfig::CONFIG, RbConfig::MAKEFILE_CONFIG].each { |config| config[key] = ENV.fetch(name).dup }
      end
      RbConfig::CONFIG["CPP"] = "#{ENV.fetch('FLEDGE_CC')} -E" if ENV.key?("FLEDGE_CC")
      if ENV.key?("FLEDGE_RUBY")
        ruby = ENV.fetch("FLEDGE_RUBY")
        name = File.basename(ruby, RbConfig::CONFIG["EXEEXT"].to_s)
        { "bindir" => File.dirname(ruby), "ruby_install_name" => name }.each do |key, value|
          [RbConfig::CONFIG, RbConfig::MAKEFILE_CONFIG].each { |config| config[key] = value.dup }
        end
      end
    RUBY

    # What the runtime's Ruby loads after TOOLS, before mkmf, for an
    # extension: mkmf made to link the shared object a desktop's makes, its Init function its own,
    # against +FLEDGE_LIBRUBYARG+, which mkmf leaves out of the Makefile
    # for a Ruby with no shared libruby (<tt>init_mkmf</tt>, line 2801
    # at ruby/ruby's tag v4_1_0_preview2), with +FLEDGE_DLDFLAGS+ added
    # to its link and
    # +FLEDGE_LDSHAREDXX+, when set, linking C++: an extension with C++
    # sources, and one whose <tt>extconf.rb</tt> names a desktop's C++
    # runtime (<tt>-lc++</tt>, <tt>-lstdc++</tt>), whose name it takes
    # out, since the phone's C++ link chooses the phone's C++ runtime
    # itself (Linking.cxx_runtime?). Its run path holds only the folders
    # in +FLEDGE_DLDFLAGS+: mkmf would add each folder it links from
    # (<tt>RPATHFLAG</tt>, which mkmf reads as it loads, line 2992), and
    # this computer's folders don't exist on the phone. mkmf
    # reads <tt>$LIBRUBYARG</tt> and <tt>$DLDFLAGS</tt> only as
    # <tt>create_makefile</tt> writes the Makefile, so they are set
    # there, where an <tt>extconf.rb</tt> a Rakefile runs reaches them
    # too.
    SHARED_LINK = <<~'RUBY'
      [RbConfig::CONFIG, RbConfig::MAKEFILE_CONFIG].each do |config|
        config["RPATHFLAG"] = ""
        config["LDSHAREDXX"] = ENV.fetch("FLEDGE_LDSHAREDXX").dup if ENV.key?("FLEDGE_LDSHAREDXX")
      end
      module FledgeSharedLink
        CXX_RUNTIME = /(?:\A|\s)-l(?:c\+\+|stdc\+\+)(?=\s|\z)/
        def create_makefile(target, *rest, &block)
          # mkmf takes the Ruby it runs on for the one it builds for, and
          # for a mingw Ruby has every object depend on ruby/win32.h.
          $mingw = nil
          $LIBRUBYARG = ENV.fetch("FLEDGE_LIBRUBYARG").dup
          $DLDFLAGS << " #{ENV.fetch('FLEDGE_DLDFLAGS', '')}"
          if ENV.key?("FLEDGE_LDSHAREDXX") && $libs.match?(CXX_RUNTIME)
            $libs = $libs.gsub(CXX_RUNTIME, "")
            CONFIG["LDSHARED"] = CONFIG["LDSHAREDXX"]
          end
          super
        end
      end
      module MakeMakefile
        prepend FledgeSharedLink
      end
    RUBY

    # What the runtime's Ruby loads before an <tt>extconf.rb</tt>: the
    # phone's tools (TOOLS), mkmf made to link the shared object a
    # desktop's makes (SHARED_LINK, Library), and a report of where it
    # ran. Its <tt>create_makefile</tt> is prepended in front of
    # SHARED_LINK's, so that +super+ reaches it and then mkmf's: an alias
    # of <tt>create_makefile</tt> in MakeMakefile would name SHARED_LINK's
    # prepended method, whose +super+ then finds none.
    #
    # RubyGems is loaded, once the phone's <tt>rbconfig.rb</tt> is, as on
    # a desktop, where RubyGems runs an <tt>extconf.rb</tt> with
    # <tt>Gem.ruby</tt> and RubyGems loaded
    # (<tt>Gem::Ext::ExtConfBuilder.build</tt>,
    # <tt>lib/rubygems/ext/ext_conf_builder.rb</tt>, line 26 at Ruby
    # 4.1.0-preview1): sassc 2.4.0's reads <tt>Gem::Platform.local</tt>,
    # which is then made from the phone's <tt>RbConfig::CONFIG["arch"]</tt>.
    SHIM = TOOLS + SHARED_LINK + <<~'RUBY'
      require "rubygems"
      require "json"
      require "mkmf"
      module FledgeReport
        def create_makefile(target, *rest, &block)
          result = super
          reports = File.exist?(ENV.fetch("FLEDGE_REPORT")) ? JSON.parse(File.read(ENV.fetch("FLEDGE_REPORT"))) : []
          reports << { "feature" => target, "library" => "#{File.basename(target)}.#{CONFIG['DLEXT']}", "libs" => $libs, "dir" => Dir.pwd }
          File.write(ENV.fetch("FLEDGE_REPORT"), JSON.generate(reports))
          result
        end
      end
      module MakeMakefile
        prepend FledgeReport
      end
    RUBY

    # What the extensions of one target came to: the extensions built as
    # files, the libraries for Ruby's ffi that Rakefiles built, and the
    # static libraries from outside the gems that the extensions link,
    # made dynamic.
    class TargetBuild < Data.define(:target, :libraries, :ffi_libraries, :foreign_libraries)
      ##
      # :attr_reader: target
      # The Target compiled for.

      ##
      # :attr_reader: libraries
      # The Library of each extension, which Ruby loads from its file.

      ##
      # :attr_reader: ffi_libraries
      # The FfiLibrary of each shared library a Rakefile built that is no
      # extension of Ruby's.

      ##
      # :attr_reader: foreign_libraries
      # The ForeignLibrary of each static library from outside its gem
      # that an extension links, which the app links too.

      # Creates it, with no ForeignLibrary unless +foreign_libraries+
      # names some.
      def initialize(foreign_libraries: [], **)
        super
      end
    end

    # What one gem's extensions came to for one target.
    class GemBuild < Data.define(:libraries, :ffi_libraries, :foreign_libraries, :left)
      ##
      # :attr_reader: libraries
      # The Library of each extension.

      ##
      # :attr_reader: ffi_libraries
      # The FfiLibrary of each shared library that is no extension of
      # Ruby's.

      ##
      # :attr_reader: foreign_libraries
      # The ForeignLibrary of each static library from outside the gem that
      # an extension links.

      ##
      # :attr_reader: left
      # The Entry of each file the build left in the gem's folder
      # (LeftFiles.of), with paths relative to the app's Ruby root.
    end

    # What #call returns: what each target compiled to, and the
    # files the gems' builds left alike for every target and those each
    # target's left for itself (LeftFiles).
    class Built < Data.define(:targets, :ndk, :left, :apart)
      ##
      # :attr_reader: targets
      # Each target's TargetBuild, by the target's name.

      ##
      # :attr_reader: ndk
      # The NDK::NDK that compiled them, for Android; +nil+ for iOS.

      ##
      # :attr_reader: left
      # The Entry of each file every target's build of a gem left alike
      # in the gem's folder (LeftFiles.common), with paths relative to
      # the app's Ruby root, as the gems' entries are.

      ##
      # :attr_reader: apart
      # The Entry of each file a target's build of a gem left in the
      # gem's folder that not every target's left alike
      # (LeftFiles.apart), by the target's name, with paths relative to
      # the app's Ruby root.

      # What +gems+ came to together: each gem's GemBuild by the name of its
      # target. +targets+ are the Target of each name.
      def self.of(gems, targets:, ndk: nil)
        builds = targets.to_h { |target| [target.name, together(target, gems.map { |build| build.fetch(target.name) })] }
        lefts = gems.map { |build| build.transform_values(&:left) }
        apart = {} # : Hash[String, Array[Entry]]
        lefts.each { |left| LeftFiles.apart(left).each { |name, entries| (apart[name] ||= []).concat(entries) } }
        new(targets: builds, ndk:, left: lefts.flat_map { |left| LeftFiles.common(left.values) }, apart:)
      end

      # The TargetBuild of +builds+, each gem's GemBuild for +target+.
      private_class_method def self.together(target, builds) # :nodoc:
        TargetBuild.new(target:, libraries: builds.flat_map(&:libraries), ffi_libraries: builds.flat_map(&:ffi_libraries),
          foreign_libraries: builds.flat_map(&:foreign_libraries).uniq)
      end
    end

    # The folder a gem's build for +target+ puts first on the load path
    # of this computer's Ruby, written under +work+: an rbconfig.rb alone,
    # which loads the phone's at its own path, from which it derives its
    # TOPDIR and every folder it names (<tt>tool/mkconfig.rb</tt>, line
    # 193 at Ruby 4.1.0-preview1). The phone's archdir itself is not
    # put there: this computer's Ruby would load the phone's extensions
    # from it in place of its own, as the iOS runtime's Ruby, which keeps
    # its extensions at a desktop's paths, has them in a folder of the
    # name a Mac's Ruby has (arm64-darwin) with the same file extension,
    # and dlopen refuses a library built for iOS.
    def self.rbconfig_folder(target, work)
      folder = File.join(work, "rbconfig", target.name)
      FileUtils.mkdir_p(folder)
      File.write(File.join(folder, "rbconfig.rb"), "load #{File.join(target.arch_dir, 'rbconfig.rb').dump}\n")
      folder
    end

    # Why each of the gem's extensions cannot be compiled for +platform+
    # from +host+, as sentences naming +gem+ and what to do, or none, with
    # +reason+, why the project's compiled gems don't do for it
    # (VendoredGems#reason), or +nil+:
    # an extension that something other than an <tt>extconf.rb</tt> or a
    # Rakefile builds; for iOS, any but on a Mac; and, for Android, any on
    # ARM64 Windows.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::MobileExtensions.problems(gem, package, ios, host) # => []
    #--
    # SPDX-SnippetEnd
    #++
    def self.problems(gem, package, platform, host, reason: nil)
      return [] unless package.extensions?

      spec = package.spec
      advice = "Leave it out of the app's #{platform} build (gem \"#{gem.name}\", platforms: [...] in the Gemfile)"
      other = spec.extensions.reject { |path| File.basename(path) == "extconf.rb" || rake?(path) }
      unless other.empty?
        return [
"#{gem} has an extension built by #{other.join(', ')}, and Fledge compiles for #{platform} only extensions that an " \
  "extconf.rb or a Rakefile builds (an extconf.rb may run CMake first). #{advice}, or ask its author for an extconf.rb.",
]
      end
      if platform.name == "ios" && host.name != "arm64-darwin"
        return [
"#{gem} has an extension to compile for ios, which takes Xcode's compilers#{", and #{reason}" if reason}. Run fledge ios vendor on a " \
  "Mac, and bring its vendor/fledge folder here, with a commit or a copy, then write the project again. Or write the project on a Mac. " \
  "#{advice} to do without it.",
]
      end
      # Google publishes no NDK for ARM64 Windows.
      if platform.name == "android" && host.windows? && host.name != "x64-mingw-ucrt"
        return [
"#{gem} has an extension to compile for android, and the Android NDK has no toolchain for #{host}. Build the project " \
  "on x64 Windows, a Mac, or Linux. #{advice} to build it here.",
]
      end

      []
    end

    # Whether RubyGems builds the extension at +path+ with Rake, as
    # <tt>Gem::Ext::Builder#builder_for</tt> chooses: a path that names
    # a Rakefile or an <tt>mkrf_conf</tt> script, and neither an
    # <tt>extconf</tt> nor a <tt>configure</tt>, which it tries first.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::MobileExtensions.rake?("ext/digest/Rakefile") # => true
    #--
    # SPDX-SnippetEnd
    #++
    def self.rake?(path)
      !path.match?(/extconf|configure/) && path.match?(/rakefile|mkrf_conf/i)
    end

    # Creates the compiler.
    #
    # [platform] The Fledge::MobilePlatform compiled for.
    # [packages] The app's gems' packages by gem (Fledge::GemPackage,
    #            Fledge::GitPackage, or Fledge::PathPackage); those with
    #            an extension are compiled.
    # [build_args] Each gem's build options by its name, which are its
    #              extconf.rb's arguments.
    # [host] The Fledge::Platform of this computer.
    # [runtimes] The Fledge::Runtimes that finds this computer's runtime,
    #            whose Ruby runs mkmf.
    # [work] A folder of the build's own, which the caller removes.
    # [log] Where the compilers' output goes, such as <tt>$stderr</tt>.
    # [gem_dir] The runtime's gem folder, relative to the app's Ruby root,
    #           where the gems' entries install them (Library.links).
    # [env] The environment to start from (default: +ENV+).
    # [dependencies] The packages of the gems those gems depend on, by
    #                gem (default: none), whose code an extconf.rb may
    #                require, as rb-sys's is.
    # [names] The SpacelessNames that names this build's folders, the
    #         runtime, and the NDK for the compilers, which the caller
    #         closes once it has what the build made.
    # [host_tree] The root of this computer's runtime, already unpacked,
    #             which the build runs and never changes (default: the
    #             runtime unpacked into +work+).
    # [hidden] The Fledge::HiddenFolders to take out of what the builds
    #          leave (default: none).
    def initialize(platform:, packages:, build_args:, host:, runtimes:, work:, log:, gem_dir:, env: ENV, dependencies: {}, host_tree: nil, ndk_places: NDK::Places.new, names:, hidden: nil)
      @platform = platform
      @gem_dir = gem_dir
      @packages = packages
      @dependencies = dependencies
      @host_tree = host_tree
      @build_args = build_args
      @host = host
      @runtimes = runtimes
      @work = work
      @env = env
      @ndk_places = ndk_places
      @hidden = hidden
      @names = names
      @temporary = {} # : Hash[String, String]
      @log = log
      @runner = Runner.new(log:, env:, host:)
      @ndk = nil # : NDK?
      @ruby = nil # : String?
      @rake_build = nil # : RakeBuild?
      @extconf_build = nil # : ExtconfBuild?
      @load_path = nil # : Array[String]?
    end

    # Compiles each gem with an extension, for every target of the phone,
    # against the runtime unpacked at +tree+, and returns a Built. Raises
    # Fledge::Error when a compiler or tool is missing or a gem's
    # extension does not compile, naming the gem and target; the
    # compiler's output is in the log.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   compiler.call(tree).targets.size # => 2
    #--
    # SPDX-SnippetEnd
    #++
    def call(tree)
      targets = prepare(tree)
      Built.of(compile_for(targets).values, targets:, ndk: @ndk)
    end

    # Compiles as #call does, and returns the GemBuild of each gem for each
    # target, by the target's name, by gem.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   compiler.builds(tree).values.map(&:keys) # => [["ios-arm64", "ios-arm64-simulator"]]
    #--
    # SPDX-SnippetEnd
    #++
    def builds(tree)
      compile_for(prepare(tree))
    end

    # Finds the compilers of the runtime at +tree+, and returns its targets.
    private def prepare(tree)
      @ndk = (@platform.name == "android") ? NDK.find(@ndk_places, host: @host) : nil
      targets(tree, @ndk)
    end

    # The GemBuild of each gem with an extension for each of +targets+, by
    # the target's name, by gem.
    private def compile_for(targets)
      @packages.select { |_, package| package.extensions? }.to_h { |gem, package| [gem, gem_builds(targets, gem, package)] }
    end

    # The compilers' targets of the runtime at +tree+ with +ndk+, after
    # the build folder, the runtime, and the NDK are given names with no
    # space in them (SpacelessNames), before anything compiles.
    private def targets(tree, ndk)
      @work = @names.fresh(@work)
      @hidden = @hidden&.with(@work)
      @temporary = @names.temporary_environment
      aimed = ndk && NDK.new(@names.link(ndk.root), host: @host)
      Targets.new(work: @work).call(@names.link(tree), aimed)
    end

    # The GemBuild of +package+'s extensions for each of +targets+, by the
    # target's name.
    private def gem_builds(targets, gem, package)
      naming(gem) do
        targets.to_h { |target| [target.name, compile(target, gem, package, @build_args.fetch(gem.name, []))] }.tap { |builds| same_files(gem, builds.values) }
      end
    end

    # Yields, and raises each Fledge::Error of it as a GemError about +gem+,
    # unless it is one about another gem already, as a Rakefile's host
    # dependency that did not compile is.
    private def naming(gem)
      yield
    rescue GemError
      raise
    rescue Error => e
      raise GemError.new(e.message, gems: [gem.name])
    end

    # Refuses +builds+, those of +gem+, whose targets have different
    # extensions.
    private def same_files(gem, builds)
      features = builds.map { |build| build.libraries.map(&:feature) }.uniq
      return if features.size <= 1

      raise Error, "#{gem}'s build made different extensions for each target of #{@platform}: #{features.map(&:inspect).join(' and ')}"
    end

    # Compiles +package+'s extensions for +target+, in a folder of their
    # own, and returns their GemBuild, each Library in it with the paths
    # where a desktop has its file, and so each library for Ruby's ffi.
    private def compile(target, gem, package, args)
      root = Sources.unpack(package, File.join(@work, target.name, package.spec.full_name))
      reports = package.spec.extensions.flat_map do |extension|
        self.class.rake?(extension) ? rake(target, gem, package, root, extension, args) : [extconf(target, gem, package, root, extension, args)]
      end
      libraries = reports.grep(Library) # : Array[Library]
      ffi_libraries = reports.grep(FfiLibrary) # : Array[FfiLibrary]
      foreign_libraries = extconf_build.foreign_libraries(target, gem)
      [*reports, *foreign_libraries].each { |library| @hidden&.hide_in_library(library.path) }
      GemBuild.new(libraries:, ffi_libraries:, foreign_libraries:, left: left_files(package, root))
    end

    # What the build of +package+ in +root+ left there for the app, by its
    # paths in the app's Ruby root.
    private def left_files(package, root)
      where = package.installed_path(@gem_dir)
      left = LeftFiles.of(package, root).map { |entry| entry.with(path: "#{where}/#{entry.path}") }
      @hidden&.hide_in(left) || left
    end

    # What the Rakefile at +extension+, a path in +package+'s gem
    # unpacked at +root+, built (RakeBuild), with the paths where a
    # desktop has each library for Ruby's ffi, and each Library's: in
    # the gem, where the build left it, since RubyGems copies only what a
    # Rakefile installs.
    private def rake(target, gem, package, root, extension, args)
      rake_build.call(target, gem, package.spec, root, extension, args).map do |built|
        case built
        when FfiLibrary then built.with(links: FfiLibrary.links(package, built.file, gem_dir: @gem_dir))
        when Library then built.with(links: FfiLibrary.links(package, in_gem(root, built.path), gem_dir: @gem_dir))
        else built
        end
      end
    end

    # The path of +path+, a file under +root+, in the gem unpacked there.
    private def in_gem(root, path)
      File.realpath(path).delete_prefix("#{File.realpath(root)}/")
    end

    # The name RubyGems gives a gem's extension folder in the Ruby of
    # +target+ (Gem.extension_api_version): the gem folder's name, with
    # <tt>-static</tt> unless its rbconfig.rb says Ruby is a shared
    # library, as the Android runtime's is (RuntimeContents#extension_api).
    private def extension_api(target)
      shared = File.read(File.join(target.arch_dir, "rbconfig.rb")).match?(RuntimeContents::SHARED)
      "#{File.basename(@gem_dir)}#{'-static' unless shared}"
    end

    # Compiles the extension the <tt>extconf.rb</tt> at +extension+, a
    # path in +package+'s gem unpacked at +root+, builds (ExtconfBuild),
    # with Cargo when the gem depends on rb_sys, on iOS with each static
    # library its link takes from outside its gem made dynamic
    # (ExtconfBuild), since an app's host may call it too, as sdl_phone's
    # calls SDL3. Returns its Library, with the paths where a desktop has
    # its file; or, on iOS, a library with no Init function is a library
    # for Ruby's ffi, as sassc's <tt>extconf.rb</tt> builds libsass, and
    # its FfiLibrary is returned instead (#built_as_file).
    private def extconf(target, gem, package, root, extension, args)
      rust = package.spec.runtime_dependencies.any? { |dependency| dependency.name == "rb_sys" }
      folder = File.dirname(File.join(root, extension))
      library = extconf_build.call(target, gem, folder, File.basename(extension), args, rust:, within: (root if target.abi.nil?))
      built_as_file(target, package, library)
    end

    # +library+, an extension built as a file for +target+, with the
    # paths where a desktop has its file (Library.links); or, on iOS, one
    # that exports no Init function, as a library for Ruby's ffi
    # (#ffi_library).
    private def built_as_file(target, package, library)
      apple = target.abi.nil?
      if apple && !defines?(library.path, "Init_#{File.basename(library.feature)}")
        return ffi_library(target, package, FfiLibrary.new(gem: library.gem, file: library.file, path: library.path, links: []))
      end

      library.with(links: Library.links(package, library.feature, platform: apple ? @platform.gem_platforms.first : target.name,
        gem_dir: @gem_dir, api: extension_api(target), ext: File.extname(library.path).delete_prefix(".")))
    end

    # Whether +path+, a Mach-O file built for an iOS slice, defines the
    # global function +name+, as Xcode's nm reads its symbol
    # table. Xcode's nm is LLVM's, which reads an object's names from the
    # LLVM bitcode it carries, where it has some, and stops at bitcode
    # from a newer LLVM than its own, as Rust's standard library can
    # carry; <tt>--no-llvm-bc</tt> reads no bitcode.
    private def defines?(path, name)
      names = Command.read("xcrun", "nm", "--defined-only", "--extern-only", "-j", "--no-llvm-bc", path, install: Xcode::INSTALL)
      names.lines.include?("_#{name}\n")
    end

    # +library+, a library for Ruby's ffi an <tt>extconf.rb</tt> built
    # for +target+ (ExtconfBuild#ffi_library), whose file is its feature's, at the path in
    # +package+'s gem where a desktop's RubyGems copies it, the gem's
    # first require path joined to that file, with the paths where a
    # desktop has it (Library.links).
    private def ffi_library(target, package, library)
      folder = package.spec.require_paths.find { |path| !File.absolute_path?(path) }
      ext = File.extname(library.file).delete_prefix(".")
      links = Library.links(package, library.file.delete_suffix(".#{ext}"), platform: @platform.gem_platforms.first, gem_dir: @gem_dir,
        api: extension_api(target), ext:)
      library.with(file: folder ? "#{folder}/#{library.file}" : library.file, links:)
    end

    # What every command of the build starts from (Runner#clean_env), with
    # a temporary folder of no space where the computer's has one.
    private def environment
      @runner.clean_env.merge(@temporary)
    end

    # The builder of extensions an <tt>extconf.rb</tt> builds
    # (ExtconfBuild), with the gems its gem depends on on its load path.
    private def extconf_build
      @extconf_build ||= ExtconfBuild.new(ruby:, work: @work, load_path:, environment:, run: @runner)
    end

    # The builder of extensions a Rakefile builds (RakeBuild), with the
    # gems the Rakefiles' gems depend on, compiled for this computer, on
    # its load path (HostGems).
    private def rake_build
      @rake_build ||= begin
        specs = @packages.values.map(&:spec).select { |spec| spec.extensions.any? { |path| self.class.rake?(path) } }
        build = NativeBuild.new(platform: @host, runtimes: @runtimes, work: File.join(@work, "host-gems"), log: @log, env: @env.to_h.merge(@temporary))
        gems = HostGems.new(specs:, dependencies: @dependencies, build:, work: File.join(@work, "host-gems", "gems"))
        RakeBuild.new(ruby:, work: @work, environment:, run: @runner, load_path: gems.load_path, built_for: BuiltFor.new(ndk: @ndk))
      end
    end

    # The folders of the code of the gems the compiled gems depend on,
    # unpacked once, for each extconf.rb's load path.
    private def load_path
      @load_path ||= @dependencies.values.flat_map do |package|
        root = Sources.unpack(package, File.join(@work, "dependencies", package.spec.full_name))
        package.spec.require_paths.map { |path| File.expand_path(path, root) }
      end
    end

    # This computer's runtime's Ruby, which runs mkmf.
    private def ruby
      @ruby ||= begin
        raise Error, "Fledge compiles no extension for #{@platform} on Windows" if @host.windows? && @platform.name != "android"

        @host.runtime_ruby(host_tree)
      end
    end

    # The root of this computer's runtime, unpacked into the build's
    # folder.
    private def host_tree
      given = @host_tree
      given ? @names.link(given) : unpack_host
    end

    private def unpack_host
      host = File.join(@work, "host")
      FileUtils.rm_rf(host)
      Archive.unpack(@runtimes.archive(@host), into: host)
      File.join(host, Dir.children(host).first.to_s)
    end
  end
end
