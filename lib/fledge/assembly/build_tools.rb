# frozen_string_literal: true

require "fileutils"
require_relative "fledge_tool"

module Fledge
  class Assembly
    # The tools an app carries, when its <tt>fledge.kdl</tt> sets
    # +build-tools+, so that it can run <tt>fledge build --from</tt> on
    # itself where no runtime is at hand.
    #
    # <tt>fledge build --from</tt> runs nothing a system lacks on macOS,
    # whose plutil, codesign, ditto, and hdiutil are in /usr/bin, and whose
    # app's program is the runtime's launcher. On Windows it needs a fresh
    # launcher of each kind, since a program keeps its app's resources,
    # and NSIS; on Linux, AppImage's runtime, for an AppImage.
    # Those are the runtime's launchers and tools folder, which no app
    # holds otherwise. This class copies them, as the runtime has them,
    # into the app's own TOOLS folder, but llvm-readobj, which reads the
    # DLLs compiled gems import, and <tt>--from</tt> compiles none.
    # Fledge itself, which every system gets there, is
    # Assembly::FledgeTool's.
    # Fledge::BuiltApp finds them there.
    #
    # NSIS is in the app only when the project chose
    # +opt-in-components+ (ADR 111): its +makensis+ holds LZMA's
    # compressor, under the CPL-1.0, which Outfit rules "opt-in only", so
    # a default app leaves it out, and <tt>--from</tt> such an app writes
    # no setup program.
    class BuildTools # :nodoc:
      # What the app leaves out of the runtime's tools folder: what reads
      # compiled gems, and the Fledge of an app <tt>--from</tt> builds
      # from, in whose place the build puts its own.
      LEFT_OUT = [FledgeTool::NAME, "llvm-readobj.exe"].freeze

      # What the app leaves out of it too unless it is on an opt-in
      # runtime.
      OPT_IN_ONLY = %w[nsis].freeze

      # The tools of +runtime+ (an Assembly::RuntimeFolder, or what
      # Fledge::BuiltApp gives in its place) for an app on +platform+,
      # and NSIS too when +opt_in+ says the app is on an opt-in runtime.
      def initialize(runtime, platform:, opt_in: false)
        @runtime = runtime
        @platform = platform
        @opt_in = opt_in
      end

      # The names of the tools an app on +platform+ leaves out because it
      # is not on an opt-in runtime (+opt_in+), in the runtime's tools
      # folder: NSIS on Windows.
      def self.unless_opt_in(platform, opt_in)
        (opt_in || !platform.windows?) ? [] : OPT_IN_ONLY
      end

      private def left_for_default
        BuildTools.unless_opt_in(@platform, @opt_in)
      end

      # Copies the tools into <tt>FOLDER/tools</tt>, when the platform
      # needs any, and returns their entries, by their paths in +folder+,
      # with the mode and the link the runtime gives each.
      def copy_into(folder)
        sources = files
        return [] if sources.empty?

        target = File.join(folder, TOOLS)
        FileUtils.mkdir_p(target)
        sources.each { |source| FileUtils.cp_r(source, target, preserve: true) }
        copied = sources.map { |source| "#{TOOLS}/#{File.basename(source)}" }
        [*launcher_entries, *@runtime.tool_entries.select { |entry| copied.any? { |path| entry.path == path || entry.path.start_with?("#{path}/") } }]
      end

      # The entries of the launchers among the tools, which a Windows app
      # carries.
      private def launcher_entries
        return [] unless @platform.windows?

        [LAUNCHER, WINDOWED_LAUNCHER].map { |name| @runtime.launcher_entry(name).with(path: "#{TOOLS}/#{@platform.executable(name)}") }
      end

      # The files and folders to copy: on Windows the launchers, and the
      # tools folder's contents but LEFT_OUT.
      private def files
        tools = @runtime.tools
        held = tools ? (Dir.children(tools).sort - LEFT_OUT - left_for_default).map { |name| File.join(tools, name) } : [] # : Array[String]
        return held unless @platform.windows?

        [LAUNCHER, WINDOWED_LAUNCHER].map { |name| @runtime.launcher(name) } + held
      end
    end
  end
end
