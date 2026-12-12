# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require "fileutils"
require_relative "linux"

class RuntimeBuilder
  # glibc Linux on Outfit's ruby (ADR 110): Outfit's ruby as its release
  # publishes it, Outfit's default ruby in a default runtime and its
  # opt-in ruby in a copyleft runtime, with Fledge's launcher, which
  # loads the ruby's shared libruby when it starts
  # (runtime/launcher/loaded_ruby.c); Fledge's bin/ruby in place of
  # Outfit's, linked against that libruby; Fledge's RubyGems defaults; and
  # AppImage's runtime. Outfit's notices and SBOM move to
  # LicenseAudit::OutfitRuby::FOLDER, and no other file of Outfit's
  # changes: the license audit leaves those files to Outfit's
  # (LicenseAudit::OutfitRuby), so the build strips, prunes, and
  # relocates none of them.
  class OutfitLinux < Linux
    # The shared libraries the launcher may need: glibc's.
    SYSTEM = /\A(?:libc\.so\.6|libm\.so\.6|libdl\.so\.2|libpthread\.so\.0|librt\.so\.1|ld-linux[-\w.]*\.so\.\d)\z/

    def build(stage)
      unpack(stage)
      @prefix = stage
      lib = File.join(stage, "lib")
      libruby = libruby_name(stage)
      link(File.join(stage, "launcher"), launcher_sources, ["-DFLEDGE_LIBRUBY=\"#{libruby}\""], ["-ldl"])
      check_needs(File.join(stage, "launcher"), nil, [])
      link(File.join(stage, "bin", "ruby"), ruby_sources, [],
        ["-L#{lib}", "-Wl,-rpath-link,#{lib}", "-lruby", "-ldl", "-Wl,--disable-new-dtags,-rpath,$ORIGIN/../lib"])
      check_needs(File.join(stage, "bin", "ruby"), "$ORIGIN/../lib", [libruby])
      finish(stage)
    end

    # Puts AppImage's runtime into tools/, and raises when a file needs a
    # newer glibc than the floor.
    def finish(stage)
      copy_appimage_runtime(File.join(stage, "tools", "appimage-runtime"))
      check_glibc_floor(stage)
    end

    # Unpacks the ruby of Outfit's that this runtime takes into +stage+,
    # moves its notices and SBOM to where Fledge's notices name them, and
    # adds Fledge's RubyGems defaults.
    private def unpack(stage)
      archive = @builder.fetch_pin(@builder.outfit_pin)
      FileUtils.mkdir_p(stage)
      @builder.run("tar", "-xzf", archive, "-C", stage, "--strip-components=1", "--no-same-owner")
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
    # +output+ with +libraries+, and strips it, as Linux#compile does a
    # program that holds libruby.
    private def link(output, sources, flags, libraries)
      cc = ENV.fetch("CC", "cc")
      analyze_with_gcc(cc, sources, *flags)
      FileUtils.mkdir_p(File.dirname(output))
      objects = compile_objects(cc, output, sources, *Hardening::COMPILE.fetch(:glibc), *flags)
      @builder.run(cc, *objects, *Hardening::LINK.fetch(:glibc), "-static-libgcc", *libraries, "-o", output)
      @builder.run("strip", "--strip-unneeded", output)
    end

    private def ruby_file
      "loaded_ruby.c"
    end

    # Raises unless the program +output+ has the run path +rpath+ as an
    # RPATH, which LD_LIBRARY_PATH can't override, or none when +rpath+ is
    # nil, and needs only glibc's libraries and +libraries+.
    private def check_needs(output, rpath, libraries)
      dynamic = @builder.capture("readelf", "-d", output)
      raise "#{output} has a RUNPATH, which LD_LIBRARY_PATH overrides" if dynamic.include?("(RUNPATH)")
      raise "#{output} has an RPATH, and needs none" if rpath.nil? && dynamic.include?("(RPATH)")
      raise "#{output} has no RPATH of #{rpath}" if rpath && !dynamic.include?("Library rpath: [#{rpath}]")

      needed = dynamic.scan(/\(NEEDED\)\s+Shared library: \[([^\]]+)\]/).flatten
      foreign = needed.grep_v(SYSTEM) - libraries
      raise "#{output} needs libraries a runtime does not ship: #{foreign.join(', ')}" unless foreign.empty?
    end
  end
end
