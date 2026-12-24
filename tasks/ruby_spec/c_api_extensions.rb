# frozen_string_literal: true

require "fileutils"
require_relative "../../lib/fledge"

class RubySpec
  # The extensions of optional's specs of the C API, compiled for a phone
  # before its app is built. As each spec file loads, the specs' helper
  # compiles that file's extension with mkmf and make
  # (optional/capi/spec_helper.rb, compile_extension), and a phone has
  # neither. So the check compiles each extension on the computer that
  # builds the app, as Fledge compiles a gem's extension for a phone:
  # mkmf runs with the phone's rbconfig.rb, the runtime's headers and
  # library, and the compilers of Xcode or the NDK
  # (Fledge::MobileExtensions::ExtconfBuild), from an extconf.rb that
  # asks mkmf for what the helper's asks for. Each file goes into FOLDER
  # of the project, beside main.rb, and phone_config.rb makes the specs
  # load it from there. ruby/spec's folder for them, ext/ in the folder
  # of ruby/spec, is one its .gitignore lists, and fledge leaves out of
  # an app what git ignores.
  #
  # The target is the one a run uses: the iOS Simulator's arm64 slice,
  # and the Android emulator's x86_64 ABI.
  class CApiExtensions
    # The target of each phone's run, by the name MobileExtensions::Targets
    # gives it.
    TARGETS = { "ios" => "ios-arm64-simulator", "android" => "x86_64-linux-android" }.freeze

    # The folder of the extensions' C sources, and the header they share,
    # in ruby/spec.
    SOURCES = File.join("optional", "capi", "ext")
    HEADER = "rubyspec.h"

    # The project's folder of the compiled files, which phone_config.rb
    # loads them from.
    FOLDER = "c_api_extensions"

    # The text of the extconf.rb of the extension +name+: the one
    # compile_extension writes, without its lines for a Ruby that is built
    # and not installed ($extout and buildlibdir).
    def self.extconf(name)
      "require \"mkmf\"\nappend_cflags \"-Wno-declaration-after-statement\"\ncreate_makefile(#{name.dump})\n"
    end

    # The C source of each extension in the project at +project+, which
    # holds ruby/spec as spec/.
    def self.sources(project)
      Dir.glob(File.join(project, "spec", SOURCES, "*_spec.c"))
    end

    # What ExtconfBuild calls the gem it builds for, in its messages.
    Origin = Data.define(:name) do
      def to_s = name
    end
    ORIGIN = Origin.new(name: "ruby/spec")

    # For +phone+ ("ios" or "android"), from the runtimes in the folder
    # +runtimes+: the phone's, and this computer's (+host+), whose Ruby
    # runs mkmf. The work happens in +work+, and the tools' output goes
    # to +log+. +env+ is the environment, where the NDK is found.
    def initialize(phone:, runtimes:, work:, log:, env: ENV, host: Fledge::Platform.local)
      @phone = phone
      @runtimes = Fledge::Runtimes.new(folder: File.expand_path(runtimes), unchecked: true, cache_home: env["XDG_CACHE_HOME"])
      @work = work
      @log = log
      @env = env
      @host = host
    end

    # Compiles every extension of the project at +project+ for the
    # phone's target, and returns the files.
    def call(project)
      FileUtils.rm_rf(@work)
      FileUtils.mkdir_p(@work)
      target = target(unpack(Fledge::MobilePlatform.find(@phone), "phone"))
      runner = Fledge::MobileExtensions::Runner.new(log: @log, env: @env, host: @host)
      ruby = @host.runtime_ruby(unpack(@host, "host"))
      build = Fledge::MobileExtensions::ExtconfBuild.new(ruby:, work: @work, load_path: [], environment: runner.clean_env, run: runner)
      compile(project, target, build)
    end

    # Compiles the extension of each source of the project at +project+
    # with +build+ (ExtconfBuild) for +target+, each in a separate folder
    # that holds the source, the header, and an extconf.rb, and copies
    # each file to the project's FOLDER. Returns the files.
    def compile(project, target, build)
      into = File.join(project, FOLDER)
      FileUtils.mkdir_p(into)
      CApiExtensions.sources(project).map do |source|
        name = File.basename(source, ".c")
        folder = stage(source, name)
        library = build.call(target, ORIGIN, folder, "extconf.rb", [], rust: false)
        File.join(into, "#{name}#{File.extname(library.path)}").tap { |file| FileUtils.cp(library.path, file) }
      end
    end

    # A new folder for the extension +name+, with its +source+, the
    # header beside it, and its extconf.rb.
    private def stage(source, name)
      folder = File.join(@work, "extensions", name)
      FileUtils.mkdir_p(folder)
      FileUtils.cp([source, File.join(File.dirname(source), HEADER)], folder)
      File.write(File.join(folder, "extconf.rb"), CApiExtensions.extconf(name))
      folder
    end

    # Unpacks the runtime of +platform+ into a new folder +name+ of the
    # work folder, and returns its root.
    private def unpack(platform, name)
      into = File.join(@work, name)
      Fledge::Archive.unpack(@runtimes.archive(platform), into:)
      File.join(into, Dir.children(into).first.to_s)
    end

    # Where the environment says to look for an Android NDK.
    private def ndk_places
      Fledge::MobileExtensions::NDK::Places.new(folder: @env["ANDROID_NDK_ROOT"], variable: "ANDROID_NDK_ROOT",
        sdks: [@env["ANDROID_HOME"], @env["ANDROID_SDK_ROOT"]].compact)
    end

    # The phone's target, from its runtime unpacked at +tree+.
    private def target(tree)
      ndk = (@phone == "android") ? Fledge::MobileExtensions::NDK.find(ndk_places, host: @host) : nil
      Fledge::MobileExtensions::Targets.new(work: @work).call(tree, ndk).find { |each| each.name == TARGETS.fetch(@phone) } or
        raise "the #{@phone} runtime has no target #{TARGETS.fetch(@phone)}"
    end
  end
end
