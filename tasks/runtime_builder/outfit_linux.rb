# frozen_string_literal: true

require "fileutils"
require_relative "glibc_runtime"
require_relative "outfit"

class RuntimeBuilder
  # glibc Linux on Outfit's ruby (Outfit), with what every glibc Linux
  # runtime adds and checks (GlibcRuntime).
  class OutfitLinux < Outfit
    # The files of runtime/launcher/ the launcher is compiled from, and
    # those bin/ruby is, in the order they are linked.
    # LicenseAudit::SourceBundle tells a recipient how to link them again.
    LAUNCHER_FILES = %w[unix.c loaded_ruby.c scrub.c config.c bundler.c locale.c linux.c].freeze
    RUBY_FILES = %w[ruby_main.c relaunch.c config.c locale.c linux.c].freeze

    def hardening_kind
      :glibc
    end

    # Links the launcher, which names no libruby, and bin/ruby, which
    # links +libruby+ from the runtime's lib/.
    private def link_programs(stage, libruby)
      lib = File.join(stage, "lib")
      glibc = GlibcRuntime.new(@builder)
      launcher = File.join(stage, "launcher")
      link(launcher, launcher_sources, ["-DFLEDGE_LIBRUBY=\"#{libruby}\""], ["-ldl"])
      glibc.check_links(launcher, rpath: nil)
      ruby = File.join(stage, "bin", "ruby")
      link(ruby, ruby_sources, [], ["-L#{lib}", "-Wl,-rpath-link,#{lib}", "-lruby", "-ldl", "-Wl,--disable-new-dtags,-rpath,$ORIGIN/../lib"])
      glibc.check_links(ruby, rpath: "$ORIGIN/../lib", libraries: [libruby])
      glibc.finish(stage)
    end

    # Compiles +sources+ with +flags+, links them into the program
    # +output+ with +libraries+, and strips it.
    private def link(output, sources, flags, libraries)
      cc = ENV.fetch("CC", "cc")
      analyze_with_gcc(cc, sources, *flags)
      FileUtils.mkdir_p(File.dirname(output))
      objects = compile_objects(cc, output, sources, *Hardening::COMPILE.fetch(:glibc), *flags)
      @builder.run(cc, *objects, *Hardening::LINK.fetch(:glibc), "-static-libgcc", *libraries, "-o", output)
      @builder.run("strip", "--strip-unneeded", output)
    end

    private def launcher_sources
      LAUNCHER_FILES.map { |file| File.join(LAUNCHER, file) }
    end

    private def ruby_sources
      RUBY_FILES.map { |file| File.join(LAUNCHER, file) }
    end

    private def os_file
      "linux.c"
    end
  end
end
