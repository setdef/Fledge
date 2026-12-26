# frozen_string_literal: true

require "open3"
require_relative "../error"
require_relative "linking"

module Fledge
  class MobileExtensions
    # What compiles a Rust extension for one target of a phone: one an
    # <tt>extconf.rb</tt> writes with rb-sys's <tt>create_rust_makefile</tt>.
    #
    # rb-sys's Makefile runs <tt>cargo rustc</tt> for the target in
    # <tt>CARGO_BUILD_TARGET</tt>, and its build script reads the Ruby it
    # compiles for from the <tt>RBCONFIG_</tt> variables that Makefile
    # exports, which come from the phone runtime's <tt>rbconfig.rb</tt>,
    # with the phone's headers (MobileExtensions::SHIM). bindgen reads those
    # headers for the target, given the target's SDK or sysroot here
    # (BINDGEN_EXTRA_CLANG_ARGS_TARGET, which bindgen documents). Cargo
    # makes the shared library a desktop's makes, the crate type the
    # gem's <tt>Cargo.toml</tt> names, which rustc links with the phone's
    # compiler, Xcode's or the NDK's, since rb-sys names RbConfig's +CC+
    # as the linker (<tt>CargoBuilder#linker_args</tt>,
    # <tt>lib/rb_sys/cargo_builder.rb</tt> at 0.9.130). The extension
    # keeps its own <tt>Init_</tt> function, which rb-sys's macro names
    # after the extension.
    #
    # Use Rust.environment for the target's variables, Rust.check for its
    # standard library, and Rust::SHIM before an <tt>extconf.rb</tt> that
    # needs rb_sys.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::MobileExtensions::Rust.triple("ios-arm64-simulator") # => "aarch64-apple-ios-sim"
    #--
    # SPDX-SnippetEnd
    #++
    module Rust
      # Rust's target for each target of a phone: an iOS slice's, and an
      # Android ABI's Ruby architecture, which is already Rust's name.
      TRIPLES = {
        "ios-arm64" => "aarch64-apple-ios",
        "ios-arm64-simulator" => "aarch64-apple-ios-sim",
        "aarch64-linux-android" => "aarch64-linux-android",
        "x86_64-linux-android" => "x86_64-linux-android",
      }.freeze

      # What the runtime's Ruby loads after MobileExtensions::SHIM for an
      # extension that needs rb_sys: rb-sys's <tt>create_rust_makefile</tt>,
      # which needs RubyGems' builder (so RubyGems, which the shim's Ruby
      # runs without, as an extconf.rb under RubyGems has it), wrapped so
      # that Cargo makes the shared library, linked against
      # +FLEDGE_LIBRUBYARG+, as SHARED_LINK links an extension mkmf makes,
      # where rb-sys links one against no Ruby off Windows, and with
      # +FLEDGE_DLDFLAGS+, the flags of every extension built for the
      # phone (Targets::DLDFLAGS, Targets::IOS_DLDFLAGS), and the report
      # names it as Rust. The library's folder goes in rustc's
      # arguments, which rb-sys's Makefile hands to the shell as words, so
      # that a folder with a space in its name stays one; the flags go in
      # rb-sys's extra Rust flags, which its Makefile exports as
      # +RUSTFLAGS+ after make expands them, as it expands
      # +FLEDGE_DLDFLAGS+ in mkmf's Makefile, so <tt>$$ORIGIN</tt>
      # reaches the linker as <tt>$ORIGIN</tt>. For iOS it
      # gives rb-sys's build script Rust's name for the system,
      # <tt>ios</tt> (FLEDGE_RUST_TARGET_OS), where the runtime's
      # <tt>rbconfig.rb</tt> records <tt>darwin</tt>, the system Ruby's
      # configure took it for: rb-sys refuses headers of another family of
      # systems than Cargo's target's, and counts <tt>darwin</tt> and
      # <tt>ios</tt> as two (<tt>RbConfig#validate_cargo_target</tt>,
      # <tt>rb-sys-build/src/rb_config.rs</tt>, lines 236 to 250 and 531
      # to 587 at 0.9.130).
      SHIM = <<~'RUBY'
        require "rubygems"
        require "shellwords"
        require "rb_sys/mkmf"
        module RbSys::Mkmf
          alias_method :fledge_create_rust_makefile, :create_rust_makefile
          def create_rust_makefile(target, &block)
            result = fledge_create_rust_makefile(target) do |config|
              block&.call(config)
              raise "Fledge compiles a Rust extension for a phone with cargo rustc, and #{target} asks for cargo build" if config.use_cargo_build

              link = ->(flags) { flags.shellsplit.flat_map { |flag| ["-C", "link-arg=#{flag}"] } }
              config.extra_rustc_args += link[ENV.fetch("FLEDGE_LIBRUBYARG")]
              config.extra_rustflags += link[ENV.fetch("FLEDGE_DLDFLAGS", "")]
              config.env = config.env.merge("RBCONFIG_target_os" => ENV.fetch("FLEDGE_RUST_TARGET_OS")) if ENV.key?("FLEDGE_RUST_TARGET_OS")
            end
            reports = File.exist?(ENV.fetch("FLEDGE_REPORT")) ? JSON.parse(File.read(ENV.fetch("FLEDGE_REPORT"))) : []
            reports << { "feature" => target, "rust" => "yes", "dir" => Dir.pwd, "library" => "#{File.basename(target)}.#{RbConfig::CONFIG['DLEXT']}" }
            File.write(ENV.fetch("FLEDGE_REPORT"), JSON.generate(reports))
            result
          end
        end
      RUBY

      # Rust's target for the phone's target +name+.
      def self.triple(name)
        TRIPLES.fetch(name) { raise Error, "Fledge knows no Rust target for #{name}" }
      end

      # The variables that aim Cargo, rustc, and bindgen at the phone's
      # target +name+: Cargo's target; for iOS, the deployment target of
      # the runtime's triple (rustc reads it) and the SDK at +sysroot+ for
      # bindgen; for Android, the NDK's compilers +cc+ and +ar+ for a
      # crate that compiles C with the cc crate, and the NDK's sysroot
      # for bindgen.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   Fledge::MobileExtensions::Rust.ios("ios-arm64", triple: "arm64-apple-ios15.0", sysroot: sdk)
      #   # => { "CARGO_BUILD_TARGET" => "aarch64-apple-ios", "IPHONEOS_DEPLOYMENT_TARGET" => "15.0", ... }
      #--
      # SPDX-SnippetEnd
      #++
      def self.ios(name, triple:, sysroot:)
        version = triple[/-ios([\d.]+)/, 1] or raise Error, "#{triple} is not a target triple of iOS"
        rust = triple(name)
        {
          "CARGO_BUILD_TARGET" => rust,
          "IPHONEOS_DEPLOYMENT_TARGET" => version,
          bindgen(rust) => "-isysroot #{sysroot}",
          "FLEDGE_RUST_TARGET_OS" => "ios",
        }
      end

      # The same for the Android target +name+ with the tools of +ndk+
      # (NDK), the compiler it names +compiler+, and clang's resource folder
      # +resource+ (NDK#resource_dir). bindgen parses with
      # the NDK's own libclang (<tt>LIBCLANG_PATH</tt>, the one folder
      # clang-sys then searches), the very clang the C build compiles
      # with, and that clang's own headers (<tt>stdarg.h</tt>,
      # <tt>stdint.h</tt>) by <tt>-resource-dir</tt>, which the NDK's
      # libclang does not find by itself: this computer's libclang may
      # have no headers for the target, or headers of another version
      # that clash with the NDK's. It gets the NDK's sysroot, and
      # the clang target +compiler+ is named for, with the API level the
      # runtime was built for (<tt>aarch64-linux-android34</tt>): left to
      # itself bindgen passes Rust's, which has none, and the NDK's
      # headers refuse a target without one (<tt>sys/cdefs.h</tt>);
      # bindgen takes an explicit <tt>--target</tt> over its own
      # (<tt>find_effective_target</tt>, <tt>bindgen/lib.rs</tt>, lines
      # 728 to 801 at 0.72.1).
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   Fledge::MobileExtensions::Rust.android("x86_64-linux-android", ndk:, compiler: "x86_64-linux-android34-clang", resource: ndk.resource_dir)
      #   # => { "CARGO_BUILD_TARGET" => "x86_64-linux-android", "CC_x86_64_linux_android" => cc, ... }
      #--
      # SPDX-SnippetEnd
      #++
      def self.android(name, ndk:, compiler:, resource:)
        rust = triple(name)
        variable = rust.tr("-", "_")
        {
          "CARGO_BUILD_TARGET" => rust,
          "CC_#{variable}" => ndk.compiler(compiler),
          "CXX_#{variable}" => ndk.compiler("#{compiler}++"),
          "AR_#{variable}" => ndk.tool("llvm-ar"),
          "LIBCLANG_PATH" => ndk.libclang_folder,
          bindgen(rust) => "--target=#{compiler.delete_suffix('-clang')} --sysroot=#{ndk.sysroot} -resource-dir #{resource}",
        }
      end

      # bindgen's variable of extra clang arguments for the Rust target
      # +rust+ alone, so that a build script compiled for this computer
      # does not get them.
      def self.bindgen(rust)
        "BINDGEN_EXTRA_CLANG_ARGS_#{rust.tr('-', '_')}"
      end
      private_class_method :bindgen

      # Raises Fledge::Error unless the Rust found in +env+ has the
      # standard library of the Rust target +rust+, saying how to add it.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   Fledge::MobileExtensions::Rust.check("aarch64-apple-ios", gem: "ferro-idna 0.1.0", env: {})
      #--
      # SPDX-SnippetEnd
      #++
      def self.check(rust, gem:, env:)
        why = lacking(rust, env:)
        raise Error, "#{gem} #{why}" if why
      end

      # What of Rust a gem's extension lacks here to compile for the Rust
      # target +rust+, with what to install, to follow the gem's name in a
      # sentence, or +nil+ when it lacks nothing.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   Fledge::MobileExtensions::Rust.lacking("aarch64-apple-ios", env: {}) # => nil
      #--
      # SPDX-SnippetEnd
      #++
      def self.lacking(rust, env:)
        folder, _, status = Open3.capture3(env, "rustc", "--print", "target-libdir", "--target", rust)
        return if status.success? && Dir.exist?(folder.strip)

        "is a Rust extension, and compiling it for #{rust} needs Rust and Cargo with Rust's standard " \
          "library for #{rust}, which this computer's Rust does not have. Install Rust, and add the target with " \
          "rustup target add #{rust}."
      rescue SystemCallError
        "is a Rust extension, and compiling it needs Rust and Cargo, which fledge could not run " \
          "here. Install Rust, and add the target with rustup target add #{rust}."
      end
    end
  end
end
