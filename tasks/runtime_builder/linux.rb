# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require "fileutils"
require_relative "glibc_runtime"
require_relative "libxcrypt"
require_relative "linked_ruby"

class RuntimeBuilder
  # Linux: link libruby whole and export its symbols (-rdynamic), take
  # libgcc's unwinder statically, and link libxcrypt dynamically from
  # the runtime's lib/ (see runtime/launcher/unix.c).
  class Linux < LinkedRuby
    # The libxcrypt that the launcher and bin/ruby load from the
    # runtime's lib/.
    LIBCRYPT = Libxcrypt::LIBRARY

    # The shared libraries the launcher may need: glibc's, and the
    # runtime's libxcrypt.
    ALLOWED = Libxcrypt::ALLOWED

    # Compiles +sources+ with libruby into the program +output+, which
    # finds the runtime's libcrypt through the RPATH +rpath+: $ORIGIN/lib
    # for the launcher at the runtime's top, $ORIGIN/../lib for bin/ruby.
    def compile(output, sources, rpath)
      xcrypt = (@xcrypt ||= @built ? @built.xcrypt : Libxcrypt.build(@builder, @build_dir))
      cc = ENV.fetch("CC", "cc")
      analyze_with_gcc(cc, sources)
      static = File.join(@prefix, "lib", "libruby-static.a")
      FileUtils.mkdir_p(File.dirname(output))
      objects = compile_objects(cc, output, sources, *Hardening::COMPILE.fetch(:glibc))
      @builder.run(cc, *objects, *Hardening::LINK.fetch(:glibc), "-rdynamic", "-static-libgcc",
        "-Wl,--whole-archive", static, "-Wl,--no-whole-archive", "-L#{File.join(xcrypt, 'lib')}", "-lcrypt",
        "-Wl,--disable-new-dtags,-rpath,#{rpath}", "-lrt", "-ldl", "-lm", "-lpthread", "-o", output)
      @builder.run("strip", "--strip-unneeded", output)
      copy_libcrypt(xcrypt, File.join(@builder.stage, "lib"))
      GlibcRuntime.new(@builder).check_links(output, rpath:, libraries: [LIBCRYPT])
    end

    # Strips debug sections from extensions, and removes the RUNPATH
    # that Ruby's build leaves in openssl.so, zlib.so, and fiddle.so: the
    # build's deps folder, which --with-openssl-dir, --with-zlib-dir, and
    # --with-libffi-dir name. No extension then looks for libraries
    # outside the runtime.
    # Then puts AppImage's runtime into tools/, and checks the glibc
    # floor (GlibcRuntime#finish).
    def finish(stage)
      Pruning.strip_extensions(@builder, File.join(stage, "lib", "ruby"))
      Dir.glob(File.join(stage, "lib", "ruby", "**", "*.so")).each do |extension|
        @builder.run("patchelf", "--remove-rpath", extension) unless @builder.capture("patchelf", "--print-rpath", extension).strip.empty?
      end
      GlibcRuntime.new(@builder).finish(stage)
    end

    private def copy_libcrypt(xcrypt, lib)
      linked = Dir.glob(File.join(xcrypt, "lib", "libcrypt.so.*")).find { |path| File.basename(path).match?(/\Alibcrypt\.so\.\d+\z/) }
      raise "libxcrypt built no libcrypt.so.N" unless linked

      FileUtils.mkdir_p(lib)
      target = File.join(lib, File.basename(linked))
      FileUtils.cp(File.realpath(linked), target)
      FileUtils.chmod(0o755, target)
      @builder.run("strip", "--strip-unneeded", target)
    end

    def hardening_kind
      :glibc
    end

    private def os_file
      "linux.c"
    end
  end
end
