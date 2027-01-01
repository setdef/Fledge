# frozen_string_literal: true

require "fileutils"
require "json"
require "open3"
require_relative "../error"
require_relative "../archive"
require_relative "../config/additional_license_obligations"
require_relative "../linux_floor"
require_relative "msys2"
require_relative "msys2_packages"
require_relative "msys2_toolchain"
require_relative "system_toolchain"

module Fledge
  class NativeBuild
    # The runtime's own Ruby, unpacked into the build's work folder, which
    # runs SCRIPT with none of the developer's Ruby settings and its own
    # gem folder. The runtime alone has what compiling a gem's extension
    # needs of Ruby: its headers and the library mkmf links against.
    class RuntimeRuby # :nodoc:
      # The Ruby of +platform+'s runtime, which +runtimes+ finds, unpacked
      # under +work+ when it first runs, its output going to +log+, in an
      # environment made from +env+, less what the Ruby installed at
      # +prefix+ (default: the one running Fledge) added to it. +glibc+ is
      # this computer's, which has to be new enough for the runtime's Ruby, and
      # +msys2+ answers the folder of a Windows computer's MSYS2, or +nil+.
      def initialize(platform:, runtimes:, work:, log:, env:, prefix: RbConfig::CONFIG.fetch("prefix"), glibc: LinuxFloor.local_glibc,
        msys2: -> { Msys2.find(env.to_h, topdir: prefix) }
      )
        @platform = platform
        @runtimes = runtimes
        @work = work
        @log = log
        @env = env
        @prefix = prefix
        @glibc = glibc
        @toolchain = platform.windows? ? Msys2Toolchain.new(packages_of(platform), find: msys2) : SystemToolchain.new(platform)
        @ruby = nil # : String?
      end

      # What compiles, for a person.
      def name
        "the runtime's Ruby"
      end

      # Raises Fledge::Error when this computer can't compile +packages+ (by
      # gem), whatever is in them, so that nobody waits for a runtime or a
      # compiler to learn it.
      def check(packages)
        check_glibc
        @toolchain.check(packages)
      end

      # Raises Fledge::Error when this computer's glibc is older than the runtime's Ruby
      # needs, which would otherwise end as a gem that did not compile.
      private def check_glibc
        glibc = @glibc
        floor = @runtimes.linux_floor(@platform)
        return if glibc.nil? || floor.nil? || floor.runs_on?(glibc)

        raise Error, "the runtime's Ruby, which compiles the app's gems and writes their executables, needs glibc #{floor.glibc} or newer, and this " \
          "computer has glibc #{glibc}. Build on a newer Linux, such as #{floor.distribution}#{opt_in_advice(glibc)}."
      end

      # Runs +source+ (default: SCRIPT) on the runtime's Ruby for +jobs+, and
      # returns what it wrote for each: where each gem and its extensions
      # went.
      def run(jobs, source: SCRIPT)
        ruby = prepare
        plan = File.join(@work, "plan.json")
        result = File.join(@work, "result.json")
        script = File.join(@work, "build.rb")
        File.write(script, source)
        File.write(plan, JSON.generate({ "home" => home, "jobs" => jobs, "result" => result, "msys2" => @toolchain.msys2, "cross" => cross? }))
        status = Open3.popen2e(env, ruby, script, plan) do |_, output, thread|
          output.each_line { |line| @log.puts line }
          thread.value
        end
        raise failed(result) unless status.success?

        JSON.parse(File.read(result))
      end

      # Whether the gems are for another platform than the Ruby's.
      private def cross?
        false
      end

      # The packages of MSYS2 that a build on +computer+, a Windows one, takes.
      private def packages_of(computer)
        Msys2Packages.compiling(computer)
      end

      # The error of a run that failed: that an extension did not compile,
      # or, when SCRIPT wrote the
      # gem whose extension did not compile, a GemError that names it. The
      # build's output, which RubyGems' own error message holds, is already
      # in the log. What the computer lacks is said last, with how to install
      # it.
      private def failed(result)
        written = JSON.parse(File.read(result))
        return Error.new(failure(nil, {})) unless written.is_a?(Hash)

        GemError.new([failure(written["failed"], written), @toolchain.advice(written.fetch("missing"), written.fetch("metadata"))].compact.join("\n"), gems: [written["name"].to_s])
      rescue SystemCallError, JSON::ParserError
        Error.new(failure(nil, {}))
      end

      # What to say of a run that failed at +gem+, of which SCRIPT wrote
      # +written+, or, with +nil+, of one that ended without naming a gem.
      private def failure(gem, written)
        "#{gem ? "gem #{gem}'s" : "a gem's"} extension did not compile for #{@platform}; the compiler's output is above"
      end

      # Unpacks the runtime, once, and returns the path of its Ruby.
      private def prepare
        @ruby ||= begin
          check_glibc
          unpack(@platform, "ruby")
        end
      end

      # Unpacks the runtime of +platform+ into the folder +name+ of the
      # build's, and returns the path of its Ruby.
      private def unpack(platform, name)
        folder = File.join(@work, name)
        FileUtils.rm_rf(folder)
        archive = @runtimes.archive(platform)
        # Of the runtimes, a Windows one alone holds no link.
        (@platform.windows? && !platform.windows?) ? Archive.unpack_without_links(archive, into: folder) : Archive.unpack(archive, into: folder)
        platform.runtime_ruby(File.join(folder, Dir.children(folder).first.to_s))
      end

      # What a project can do on a computer of +glibc+ whose platform has
      # an opt-in runtime that runs there, as the end of a sentence.
      private def opt_in_advice(glibc)
        older = @platform.linux_floor(opt_in: true)
        return "" unless older&.runs_on?(glibc)

        ", or opt in to the licenses of #{@platform}'s opt-in runtime, which needs glibc #{older.glibc}, with " \
          "#{Config::AdditionalLicenseObligations::EXAMPLE} in fledge.kdl"
      end

      # The gem folder the runtime's Ruby installs into.
      def home
        File.join(@work, "gems")
      end

      # The environment the runtime's Ruby and the compiler run in: the
      # caller's, without the developer's Ruby settings; with RubyGems
      # installing into the build's gem folder and finding gems there and
      # then in the runtime's own, as <tt>gem install</tt> on the runtime's
      # Ruby finds them, since RubyGems follows a GEM_PATH that ends in the
      # path separator with its default path
      # (Gem::PathSupport#split_gem_path, at RubyGems 4.1.0.beta2), so
      # that Gem::Ext::RakeBuilder finds the rake the runtime bundles; with
      # RubyGems reading a gem's metadata with Psych, as RubyGems 4.0
      # did, since the parser RubyGems 4.1 (4.1.0.beta2 and beta3) reads
      # it with by default gives every name in it as a BINARY string; and
      # on macOS the runtime's oldest macOS as the deployment target,
      # which clang and rustc both read; and with PKG_CONFIG_PATH less
      # the folders inside the developer's own Ruby, which jdx/ruby's
      # rbconfig.rb puts first in it whenever that Ruby starts, so that
      # what a gem links does not depend on which Ruby ran Fledge
      # (gems.md, "What the build takes from the developer's
      # environment").
      #
      # A runtime that holds the headers, static libraries, and
      # pkg-config files of the libraries its Ruby was built with puts its
      # pkg-config folder first in PKG_CONFIG_PATH and its include folder first
      # in CPATH, which gcc and clang search before the system's headers, so
      # that a gem finds those before the computer's; mkmf already links against
      # the runtime's lib/ first.
      def env
        env = @env.to_h.keys.grep(SCRUBBED).to_h { |name| [name, nil] } # : Hash[String, String?]
        given = @env.to_h["PKG_CONFIG_PATH"]
        path = pkg_config_path(given.to_s)
        env["PKG_CONFIG_PATH"] = path unless path == given
        gem_libraries(env)
        env["GEM_HOME"] = home
        env["GEM_PATH"] = "#{home}#{File::PATH_SEPARATOR}"
        env["RUBYGEMS_USE_PSYCH"] = "true"
        minimum = @platform.macos_minimum
        env["MACOSX_DEPLOYMENT_TARGET"] = minimum if minimum
        env
      end

      # Puts the unpacked runtime's pkg-config and include folders first in
      # +env+, when it has a pkg-config folder.
      private def gem_libraries(env)
        ruby = @ruby
        return unless ruby

        prefix = File.dirname(File.dirname(ruby))
        pkgconfig = File.join(prefix, "lib", "pkgconfig")
        return unless File.directory?(pkgconfig)

        rest = env.key?("PKG_CONFIG_PATH") ? env["PKG_CONFIG_PATH"] : @env["PKG_CONFIG_PATH"]
        env["PKG_CONFIG_PATH"] = [pkgconfig, rest].compact.reject(&:empty?).join(File::PATH_SEPARATOR)
        env["CPATH"] = [File.join(prefix, "include"), @env["CPATH"]].compact.reject(&:empty?).join(File::PATH_SEPARATOR)
      end

      # +given+ without any folder inside the developer's own Ruby, or nil
      # when nothing is left: such a folder describes that Ruby's
      # libraries, never the runtime's.
      private def pkg_config_path(given)
        prefix = File.expand_path(@prefix)
        folders = given.split(File::PATH_SEPARATOR).reject do |folder|
          path = File.expand_path(folder)
          path == prefix || path.start_with?("#{prefix}/")
        end
        folders.empty? ? nil : folders.join(File::PATH_SEPARATOR)
      end
    end
  end
end
