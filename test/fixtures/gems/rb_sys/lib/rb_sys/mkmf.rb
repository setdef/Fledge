# frozen_string_literal: true

require "mkmf"
require "rbconfig"
require "shellwords"

# rb-sys's create_rust_makefile, as far as Fledge relies on it: a block
# that may set Cargo's and rustc's extra arguments, the build's extra
# Rust flags, and its environment, and a Makefile whose RUSTLIB is the
# library Cargo writes for CARGO_BUILD_TARGET, or for this computer, with
# SOEXT its extension, which RB_SYS_EXTRA_CARGO_ARGS in the environment
# gives Cargo's arguments in place of the block's, with each = in them
# left as it is (lib/rb_sys/mkmf.rb, cargo_command), under which make
# exports RbConfig's ruby_version to Cargo as RBCONFIG_ruby_version and
# the extra Rust flags in RUSTFLAGS, which rustc links with RbConfig's
# CC, and whose all copies RUSTLIB to the extension's file and install
# puts that file where mkmf's would (lib/rb_sys/mkmf.rb and
# lib/rb_sys/cargo_builder.rb, linker_args, at rb_sys 0.9.130).
module RbSys
  module Mkmf
    # What the block of create_rust_makefile may set, as rb-sys's
    # RbSys::Mkmf::Config has it.
    Config = Struct.new(:extra_cargo_args, :extra_rustc_args, :extra_rustflags, :env, :use_cargo_build)

    def create_rust_makefile(target, &block)
      config = Config.new([], [], [], {}, false)
      block&.call(config)
      abort "this rb_sys runs cargo rustc, and #{target} asks for cargo build" if config.use_cargo_build
      File.write("Makefile", Mkmf.makefile(target, config))
    end

    # The Makefile of the extension +target+, with +config+.
    def self.makefile(target, config)
      windows = RbConfig::CONFIG.fetch("target_os").match?(/mingw|mswin/)
      <<~MAKE
        export RBCONFIG_ruby_version := #{RbConfig::CONFIG.fetch('ruby_version')}
        #{config.env.map { |name, value| "export #{name} := #{value}\n" }.join}CARGO ?= cargo
        RB_SYS_EXTRA_CARGO_ARGS ?= #{config.extra_cargo_args.shelljoin}
        RB_SYS_EXTRA_RUSTFLAGS ?= #{config.extra_rustflags.join(' ')}
        export RUSTFLAGS := $(RB_SYS_EXTRA_RUSTFLAGS) $(RUSTFLAGS)
        SOEXT ?= #{windows ? 'dll' : RbConfig::CONFIG.fetch('SOEXT')}
        SOEXT_PREFIX = #{'lib' unless windows}
        sitearchdir ?= #{RbConfig::CONFIG.fetch('sitearchdir')}
        RUBYARCHDIR = $(sitearchdir)/#{File.dirname(target)}
        ifneq ($(CARGO_BUILD_TARGET),)
        RUSTLIBDIR = target/$(CARGO_BUILD_TARGET)/release
        else
        RUSTLIBDIR = target/release
        endif
        RUSTLIB = $(RUSTLIBDIR)/$(SOEXT_PREFIX)#{File.basename(target)}.$(SOEXT)
        DLLIB = #{File.basename(target)}.#{RbConfig::CONFIG.fetch('DLEXT')}

        all: $(DLLIB)

        $(RUSTLIB): FORCE
        \t$(CARGO) rustc $(RB_SYS_EXTRA_CARGO_ARGS) --manifest-path Cargo.toml --target-dir target --release --lib -- #{[*link_args, *config.extra_rustc_args].shelljoin.gsub('\\=', '=')}

        $(DLLIB): $(RUSTLIB)
        \tcp $(RUSTLIB) $@

        install: $(DLLIB)
        \tmkdir -p "$(DESTDIR)$(RUBYARCHDIR)"
        \tcp $(DLLIB) "$(DESTDIR)$(RUBYARCHDIR)"

        clean:
        \trm -rf target $(DLLIB)

        FORCE:
        .PHONY: all install clean FORCE
      MAKE
    end

    # What the linker needs to make a shared library of Ruby's extension
    # here, which the extension declares Ruby's functions for: off
    # Windows, RbConfig's CC as the linker, its first word the program and
    # the rest its arguments, as rb-sys's linker_args has it, and on
    # macOS, Ruby's functions left to be found when Ruby loads it, as
    # mkmf's extensions do; on Windows, Ruby's DLL, by its import library,
    # with Rust's own linker, which is all Fledge's tests there need.
    def self.link_args
      config = RbConfig::CONFIG
      return ["-L#{config.fetch('libdir')}", "-l#{config.fetch('RUBY_SO_NAME')}"] if config.fetch("target_os").match?(/mingw|mswin/)

      linker, *arguments = Shellwords.split(RbConfig.expand(RbConfig::MAKEFILE_CONFIG.fetch("CC").dup))
      darwin = config.fetch("target_os").start_with?("darwin") ? ["-Wl,-undefined,dynamic_lookup"] : []
      ["-C", "linker=#{linker}", *[*arguments, *darwin].flat_map { |argument| ["-C", "link-arg=#{argument}"] }]
    end
  end
end

include RbSys::Mkmf
