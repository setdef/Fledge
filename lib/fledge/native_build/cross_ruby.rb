# frozen_string_literal: true

require "fileutils"
require_relative "../error"
require_relative "msys2"
require_relative "runtime_ruby"
require_relative "sought"
require_relative "target_ruby"

module Fledge
  class NativeBuild
    # This computer's runtime's Ruby, compiling gems for another platform,
    # the +target+.
    #
    # RubyGems installs each gem as it does for this computer, by the same
    # script. What differs is what the build finds: the target's RbConfig
    # (TargetRuby), the target runtime's headers and libraries and none of
    # this computer's, and the target's compilers (+tools+, such as
    # WindowsTools), whose #name and #environment it asks for.
    #
    # A gem that fails is told of by the end of its build's output. All of
    # it, with mkmf's log, goes into a file of +logs+, a folder that is not
    # the build's own, which the build removes.
    class CrossRuby < RuntimeRuby # :nodoc:
      # The variables of the developer's by which a compiler, a linker,
      # pkg-config, or CMake would take something of this computer's, or
      # another compiler than the target's.
      COMPUTERS = %w[
        AR
        ARCHFLAGS
        AS
        CC
        CFLAGS
        CMAKE_INCLUDE_PATH
        CMAKE_LIBRARY_PATH
        CMAKE_OSX_ARCHITECTURES
        CMAKE_PREFIX_PATH
        COMPILER_PATH
        CPATH
        CPLUS_INCLUDE_PATH
        CPP
        CPPFLAGS
        CXX
        CXXFLAGS
        C_INCLUDE_PATH
        LD
        LDFLAGS
        LIBRARY_PATH
        LIBS
        MACOSX_DEPLOYMENT_TARGET
        NM
        PKG_CONFIG_PATH
        PKG_CONFIG_SYSROOT_DIR
        RANLIB
        SDKROOT
        STRIP
      ].freeze

      # The time that whatever records one records, RubyGems' own for a gem
      # packed without a date, so that one gem gives the same bytes whenever
      # it is compiled.
      EPOCH = "315619200"

      # How much of a failed build's output its message has.
      LINES = 20

      # The first line of what RubyGems adds to a failed build's output, and
      # the lines, mkmf's advice, its list of options, and a backtrace, that
      # would leave no room for the compiler's.
      RUBYGEMS_OWN = /\ATo see why this extension failed to compile|\AGem files will remain installed/
      BESIDE = %r{\A\t(?:--|from )|\ACould not create Makefile due|\Alibraries and/or headers\.|\Aneed configuration options\.|\AProvided configuration options:}

      def initialize(target:, computer:, tools:, logs:, runtimes:, work:, log:, env:)
        super(platform: computer, runtimes:, work:, log:, env:)
        @target = target
        @tools = tools
        @logs = logs
        @prefix_of_target = nil # : String?
      end

      def name
        @tools.name
      end

      # Raises Fledge::Error when gems for the target can't compile here,
      # which has to be known before the compilers are downloaded.
      def check(packages)
        @runtimes.check_computer(@platform, @target)
        super
      end

      # The variables a build runs with (RuntimeRuby#env), aimed at the
      # target.
      def env
        prefix = @prefix_of_target or return super
        super.merge(COMPUTERS.to_h { |name| [name, nil] }, target_ruby(prefix), {
          "CPATH" => File.join(prefix, "include"),
          "PKG_CONFIG_LIBDIR" => File.join(prefix, "lib", "pkgconfig"),
          "GEM_PATH" => [home, *Dir.glob(File.join(File.dirname(@ruby.to_s, 2), "lib", "ruby", "gems", "*"))].join(File::PATH_SEPARATOR),
          "SOURCE_DATE_EPOCH" => EPOCH,
        }, @tools.environment(prefix, Msys2.variable(@env.to_h, "PATH").to_s))
      end

      private def cross?
        true
      end

      private def packages_of(computer)
        Msys2Packages.cross_compiling(computer)
      end

      # Unpacks the runtimes of this computer and the target, once.
      private def prepare
        @prefix_of_target ||= File.dirname(unpack(@target, "target"), 2)
        super
      end

      # What has each Ruby load TargetRuby, by a name with no folder, since
      # RUBYOPT can't hold a space, and before RubyGems, which reads RbConfig
      # as it loads.
      private def target_ruby(prefix)
        folder = File.join(@work, "target-ruby")
        FileUtils.mkdir_p(folder)
        File.write(File.join(folder, "fledge_target_ruby.rb"), TargetRuby::SOURCE)
        rbconfig = Dir.glob(File.join(prefix, "lib", "ruby", "*", "*", "rbconfig.rb")).first or raise Error, "#{@target}'s runtime has no rbconfig.rb"
        { "RUBYLIB" => folder, "RUBYOPT" => "--disable-gems -rfledge_target_ruby", "FLEDGE_RBCONFIG" => rbconfig }
      end

      private def failure(gem, written)
        return super unless gem

        output = written["output"].to_s
        [
          "gem #{gem}'s extension did not compile for #{@target}. Its build's output ends:",
          *ending(output).map { |line| "  #{line}" },
          "All of it is in #{keep(gem, output)}.",
          *Sought.new([*written["sought"]]).advice(@target),
        ].join("\n")
      end

      # The last lines of a build's +output+ in which something may say what
      # went wrong: not what RubyGems says after them of files that go with
      # the build, nor what BESIDE is.
      private def ending(output)
        lines = output.lines.map(&:rstrip).take_while { |line| !line.match?(RUBYGEMS_OWN) }
        lines.reject { |line| line.empty? || line.match?(BESIDE) }.last(LINES)
      end

      # Writes +output+, and the log of mkmf's checks, where they outlast the
      # build, and returns the file's path.
      private def keep(gem, output)
        path = File.join(@logs, "#{gem}-#{@target}.log")
        FileUtils.mkdir_p(@logs)
        checks = Dir.glob(File.join(home, "build_info", "#{gem}.mkmf.log")).map { |file| "\n#{File.basename(file)}:\n\n#{File.binread(file)}" }
        File.binwrite(path, [output, *checks].map(&:b).join)
        path
      end
    end
  end
end
