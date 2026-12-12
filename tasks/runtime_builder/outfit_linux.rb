# frozen_string_literal: true

require "fileutils"
require_relative "glibc_runtime"
require_relative "unix"

class RuntimeBuilder
  # glibc Linux on Outfit's ruby (ADR 110): Outfit's ruby as its release
  # publishes it, Outfit's default ruby in a default runtime and its
  # opt-in ruby in a copyleft runtime, with Fledge's launcher, which
  # loads the ruby's shared libruby when it starts
  # (runtime/launcher/loaded_ruby.c); Fledge's bin/ruby in place of
  # Outfit's, linked against that libruby; Fledge's RubyGems defaults; and
  # what every glibc Linux runtime adds and checks (GlibcRuntime).
  # Outfit's notices and SBOM move to LicenseAudit::OutfitRuby::FOLDER,
  # and no other file of Outfit's changes: the license audit leaves those
  # files to Outfit's (LicenseAudit::OutfitRuby), so the build strips,
  # prunes, and relocates none of them.
  class OutfitLinux < Unix
    def build(stage)
      unpack(stage)
      @prefix = stage
      lib = File.join(stage, "lib")
      libruby = libruby_name(stage)
      glibc = GlibcRuntime.new(@builder)
      launcher = File.join(stage, "launcher")
      link(launcher, launcher_sources, ["-DFLEDGE_LIBRUBY=\"#{libruby}\""], ["-ldl"])
      glibc.check_links(launcher, rpath: nil)
      ruby = File.join(stage, "bin", "ruby")
      link(ruby, ruby_sources, [], ["-L#{lib}", "-Wl,-rpath-link,#{lib}", "-lruby", "-ldl", "-Wl,--disable-new-dtags,-rpath,$ORIGIN/../lib"])
      glibc.check_links(ruby, rpath: "$ORIGIN/../lib", libraries: [libruby])
      glibc.finish(stage)
    end

    def hardening_kind
      :glibc
    end

    # Unpacks the ruby of Outfit's that this runtime takes into +stage+,
    # moves its notices and SBOM to where Fledge's notices name them, and
    # adds Fledge's RubyGems defaults.
    private def unpack(stage)
      archive = @builder.fetch_pin(@builder.outfit_pin)
      FileUtils.mkdir_p(stage)
      # tar reads the archive from its own folder, as Parity#unpack_reference
      # does, since the GNU tar on Windows' PATH reads C: in an archive's
      # path as the name of a remote host.
      @builder.run("tar", "-xzf", File.basename(archive), "-C", File.expand_path(stage), "--strip-components=1", "--no-same-owner",
        chdir: File.dirname(archive))
      moved = File.join(@build_dir, "outfit-notices")
      FileUtils.rm_rf(moved)
      FileUtils.mkdir_p(@build_dir)
      FileUtils.mv(File.join(stage, "notices"), moved)
      FileUtils.mkdir_p(File.join(stage, File.dirname(LicenseAudit::OutfitRuby::FOLDER)))
      FileUtils.mv(moved, File.join(stage, LicenseAudit::OutfitRuby::FOLDER))
      @builder.install_rubygems_defaults(File.join(stage, "lib", "ruby"))
    end

    # The name libruby gives itself, which programs that link it need and
    # the launcher opens it by: Ruby's LIBRUBY_SONAME, as Outfit's
    # bin/ruby reports it, before Fledge's takes its place.
    private def libruby_name(stage)
      @builder.capture(File.join(stage, "bin", "ruby"), "--disable=gems", "-rrbconfig", "-e", "print RbConfig::CONFIG['LIBRUBY_SONAME']")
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

    # The launcher's source that points ruby_api.h's functions at the
    # shared libruby it loads when it starts.
    private def ruby_file
      "loaded_ruby.c"
    end

    private def os_file
      "linux.c"
    end
  end
end
