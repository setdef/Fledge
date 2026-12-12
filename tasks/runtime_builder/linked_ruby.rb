# frozen_string_literal: true

require "fileutils"
require_relative "unix"

class RuntimeBuilder
  # macOS and Linux on a Ruby the runtime's build compiles from source
  # (RubyArchive), whose static libruby the launcher and bin/ruby link
  # whole (runtime/launcher/linked_ruby.c). The runtime is the launcher
  # with bin/, lib/ruby, the static libruby, and libexec/cert.pem beside
  # it.
  class LinkedRuby < Unix
    def build(stage)
      @prefix = unpack_ruby
      copy_ruby(stage)
      compile(File.join(stage, "launcher"), launcher_sources, "$ORIGIN/lib")
      compile(File.join(stage, "bin", "ruby"), ruby_sources, "$ORIGIN/../lib")
      finish(stage)
    end

    # The prefix of the Ruby the runtime is made from: Ruby built from
    # runtime/sources.yml's ruby-build pin, with musl-ruby's libraries, as
    # RubyArchive builds the Ruby Fledge publishes for developers, in the
    # job that builds the runtime, so that a move of any of those pins
    # needs no archive published first; or the Ruby an earlier build
    # compiled from the same inputs (BuiltRuby), unpacked, since each Ruby
    # it compiles is kept for later builds.
    private def unpack_ruby
      @built = ruby_archive
      store = @builder.built_rubies
      key = @builder.ruby_key
      return @built.prefix if store.unpack(key, @built)

      prefix = @built.ruby
      store.keep(key, @built)
      prefix
    end

    # Fledge's own Ruby for this platform, built in the runtime's build
    # folder with the runtime's builder.
    private def ruby_archive
      require_relative "../ruby_archive"
      RubyArchive.new(platform: @builder.platform, work: File.join(@build_dir, "ruby-build"), builder: @builder)
    end

    # Copies the Ruby's bin/ (whose ruby compile then replaces with one
    # built from the same libruby as the launcher; the rest are the gems'
    # executables), lib/ruby, Ruby's headers (include/, which require
    # "mkmf" looks for; Pruning.prune), the static libruby
    # (#copy_static_libruby), and the CA bundle.
    private def copy_ruby(stage)
      FileUtils.mkdir_p(File.join(stage, "lib"))
      FileUtils.cp_r(File.join(@prefix, "bin"), File.join(stage, "bin"))
      FileUtils.rm_f(File.join(stage, "bin", "ruby"))
      FileUtils.cp_r(File.join(@prefix, "lib", "ruby"), File.join(stage, "lib", "ruby"))
      # Ruby's own headers, which mkmf reads, and those of the libraries
      # gems compile against (#gem_libraries), and no other.
      FileUtils.mkdir_p(File.join(stage, "include"))
      Dir.glob(File.join(@prefix, "include", "ruby-*")).each { |headers| FileUtils.cp_r(headers, File.join(stage, "include")) }
      Recipe.copy_gem_libraries(gem_libraries, stage)
      FileUtils.chmod_R("u+w", [File.join(stage, "lib"), File.join(stage, "bin"), File.join(stage, "include")])
      removed = Pruning.prune(File.join(stage, "lib", "ruby"), bundled_gems)
      Pruning.prune_bin(File.join(stage, "bin"), removed)
      @builder.install_rubygems_defaults(File.join(stage, "lib", "ruby"))
      FileUtils.mkdir_p(File.join(stage, "libexec"))
      FileUtils.cp(File.join(@prefix, "libexec", "cert.pem"), File.join(stage, "libexec", "cert.pem"))
      copy_static_libruby(stage)
    end

    # The prefix that holds GEM_LIBRARIES: the one the libraries of the
    # Ruby were built into.
    private def gem_libraries
      @built.deps
    end

    # The bundled gems the runtime keeps: those of the source the Ruby
    # came from.
    private def bundled_gems
      @built.bundled_gems
    end

    # Copies the static libruby into the runtime's lib/, stripped of its
    # debug information. mkmf links the test program of every have_func,
    # have_library, and try_link against $(LIBRUBYARG), which for a static
    # Ruby is LIBRUBYARG_STATIC, -lruby.4.1-static from $(libdir)
    # (mkmf.rb, link_config, lines 541 to 553, at Ruby 4.1.0-preview1), so
    # without it an app's own running mkmf raises "The compiler failed to
    # generate an executable file". No other static library comes along:
    # lib/libcrypt.a is libxcrypt, which is LGPL, and the linker
    # finds the system's -lcrypt instead.
    #
    # A link reads the archive's code, data, symbols, and relocations,
    # never its debug information, and the launcher and bin/ruby link the
    # prefix's own copy and are stripped themselves, so strip -S, which
    # GNU's strip and Apple's both take for "debug information only",
    # leaves out what nothing reads: most of the file on Linux, where
    # Ruby's C is compiled with DWARF (165 MB to 20 MB for Fledge's musl
    # one, at Ruby 4.1.0-preview1), and on macOS the debug map of the Rust in YJIT and
    # ZJIT, which names object files only the build machine had
    # (13.3 MB to 11.5 MB).
    private def copy_static_libruby(stage)
      Dir.glob(File.join(@prefix, "lib", "libruby*-static.a")).each do |library|
        copy = File.join(stage, "lib", File.basename(library))
        FileUtils.cp(library, copy)
        FileUtils.chmod("u+w", copy)
        Pruning.strip_libruby(@builder, copy)
      end
    end

    # The launcher's source that points ruby_api.h's functions at the
    # libruby linked into it.
    private def ruby_file
      "linked_ruby.c"
    end
  end
end
