# frozen_string_literal: true

require "mkmf"
require "rbconfig"
require "shellwords"

# rb-sys's create_rust_makefile, as far as Fledge relies on it: a block
# that may set Cargo's and rustc's extra arguments and the build's
# environment, and a Makefile whose RUSTLIB is the library Cargo writes
# for CARGO_BUILD_TARGET, or for this computer, with SOEXT its extension,
# which RB_SYS_EXTRA_CARGO_ARGS in the environment gives Cargo's
# arguments in place of the block's, under which make exports RbConfig's
# ruby_version to Cargo as RBCONFIG_ruby_version, and whose install puts the
# extension where mkmf's would.
module RbSys
  module Mkmf
    # What the block of create_rust_makefile may set, as rb-sys's
    # RbSys::Mkmf::Config has it.
    Config = Struct.new(:extra_cargo_args, :extra_rustc_args, :env, :use_cargo_build)

    def create_rust_makefile(target, &block)
      config = Config.new([], [], {}, false)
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
        \t$(CARGO) rustc $(RB_SYS_EXTRA_CARGO_ARGS) --manifest-path Cargo.toml --target-dir target --release --lib -- #{[*config.extra_rustc_args, *link_args].shelljoin}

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
    # here, which the extension declares Ruby's functions for: on macOS,
    # leave them to be found when Ruby loads it, as mkmf's extensions do;
    # on Windows, Ruby's DLL, by its import library.
    def self.link_args
      config = RbConfig::CONFIG
      if config.fetch("target_os").start_with?("darwin")
        ["-C", "link-arg=-Wl,-undefined,dynamic_lookup"]
      elsif config.fetch("target_os").match?(/mingw|mswin/)
        ["-L#{config.fetch('libdir')}", "-l#{config.fetch('RUBY_SO_NAME')}"]
      else
        []
      end
    end
  end
end

include RbSys::Mkmf
