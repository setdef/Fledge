# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/gems"
require_relative "../support/loopback_server"
require "stringio"

# fledge build --target compiling, for Linux with musl on a Linux with
# glibc, a gem with a Rust extension that uses a procedural macro of its
# own crate, which Cargo compiles for the computer that builds and leaves
# in the gem's target folder.
#
# It needs a Linux with glibc that llvm-mingw runs on, the runtimes of this
# computer and of musl Linux on its processor with llvm-mingw's archive and
# musl's system files beside them in FLEDGE_RUNTIME_DIR or tmp/runtime
# (ruby tasks/cross_gems.rb fetch), the rubies of Outfit that their kits name
# there too, and Rust with that musl target.
class CrossRustMuslTest < Minitest::Test
  # The gem's build as a Makefile of rb_sys 0.9.130 runs Cargo: into
  # RB_SYS_CARGO_TARGET_DIR, or else target, in a folder for
  # CARGO_BUILD_TARGET, of which install removes the release folder alone.
  EXTCONF = <<~RUBY
    File.write("Makefile", <<~MAKE)
      RB_SYS_CARGO_TARGET_DIR ?= target
      ifneq ($(CARGO_BUILD_TARGET),)
      RUSTLIBDIR = $(RB_SYS_CARGO_TARGET_DIR)/$(CARGO_BUILD_TARGET)/release
      else
      RUSTLIBDIR = $(RB_SYS_CARGO_TARGET_DIR)/release
      endif
      all:
      \\tcargo rustc --offline --manifest-path Cargo.toml --target-dir $(RB_SYS_CARGO_TARGET_DIR) --release --lib -- -C linker=\#{RbConfig::CONFIG.fetch("CC").split.first}
      install:
      \\tmkdir -p $(DESTDIR)$(sitearchdir)/shout
      \\tcp $(RUSTLIBDIR)/libshout.so $(DESTDIR)$(sitearchdir)/shout/shout.so
      \\trm -rf $(RUSTLIBDIR)
      clean:
      \\trm -rf $(RUSTLIBDIR)
    MAKE
  RUBY

  FILES = {
    "ext/shout/extconf.rb" => EXTCONF,
    "ext/shout/Cargo.toml" => <<~TOML,
      [package]
      name = "shout"
      version = "1.0.0"
      edition = "2021"

      [lib]
      crate-type = ["cdylib"]

      [dependencies]
      macros = { path = "macros" }
    TOML
    "ext/shout/src/lib.rs" => <<~RUST,
      macros::nothing!();

      #[no_mangle]
      pub extern "C" fn Init_shout() {}
    RUST
    "ext/shout/macros/Cargo.toml" => <<~TOML,
      [package]
      name = "macros"
      version = "1.0.0"
      edition = "2021"

      [lib]
      proc-macro = true
    TOML
    "ext/shout/macros/src/lib.rs" => <<~RUST,
      use proc_macro::TokenStream;

      #[proc_macro]
      pub fn nothing(_: TokenStream) -> TokenStream {
          TokenStream::new()
      }
    RUST
    "lib/shout.rb" => "require \"shout/shout\"\n",
    "LICENSE" => "shout is MIT\n",
  }.freeze

  def setup
    @computer = Fledge::Platform.local
    skip "needs a Linux with glibc, where Cargo's procedural macros need glibc" unless @computer.os == "linux" && !@computer.musl?
    why = Fledge::LlvmMingw.problem(@computer)
    skip why if why
    @target = "#{@computer}-musl"
    @runtimes = ENV.fetch("FLEDGE_RUNTIME_DIR", File.expand_path("../../tmp/runtime", __dir__))
    need "#{@runtimes} has no #{lacking.join(' or ')}" unless lacking.empty?
    why = Fledge::MobileExtensions::Rust.lacking("#{@computer.cpu}-unknown-linux-musl", env: {})
    need "the gem #{why}" if why
    @dir = File.realpath(Dir.mktmpdir)
    @routes = {}
    @server = LoopbackServer.new(@routes)
  end

  def teardown
    @server&.stop
    FileUtils.rm_rf(@dir) if @dir
  end

  def need(message)
    flunk message if ENV["FLEDGE_REQUIRE_RUST"]
    skip message
  end

  # What the build takes from @runtimes and isn't there.
  def lacking
    platform = Fledge::Platform.find(@target)
    pins = [Fledge::LlvmMingw::Pin.of(@computer, Fledge::LlvmMingw::PINS), *Fledge::LinuxSystemFiles::Pin.of(platform, Fledge::LinuxSystemFiles::PINS)]
    [@computer, platform].map { |each| Fledge::Runtimes.kit_name(each) }.concat(pins.map { |pin| File.basename(pin.url) })
      .reject { |name| File.file?(File.join(@runtimes, name)) }
  end

  def test_the_procedural_macros_cargo_built_for_this_computer_neither_stop_the_build_nor_ship
    shout = FakeGem.build(@dir, "shout", "1.0.0", files: FILES, extensions: ["ext/shout/extconf.rb"])
    @routes["/gems/#{shout.file_name}"] = [200, {}, File.binread(shout.path)]
    root = FakeProject.write(@dir, bundled_with: FakeProject.runtime_bundler, dependencies: { "shout" => ">= 0" }, locked: [shout], remote: @server.url("/"))
    File.write(File.join(root, "exe", "my_app"), "require \"shout\"\n")
    err = StringIO.new
    env = ENV.to_h.merge("FLEDGE_RUNTIME_DIR" => @runtimes, "FLEDGE_RUNTIME_DIR_UNCHECKED" => "1", "XDG_CACHE_HOME" => File.join(@dir, "cache"))
    out = File.join(@dir, "dist")

    status = Fledge::CLI::Build.new(out: StringIO.new, err:, env:).call(["--target", @target, "--out", out, File.join(root, "exe", "my_app")])

    assert_equal 0, status, err.string
    app = Dir.glob(File.join(out, "*-#{@target}")).first.to_s
    libraries = Dir.glob("**/*.so", base: app)
    refute_empty libraries.grep(%r{/shout/shout\.so\z}), "the extension ships"
    glibc = Fledge::Binary.read(libraries.map { |path| File.join(app, path) }).select { |_, binary| binary.needed.include?("libc.so.6") }
    assert_empty glibc.keys.map { |path| path.delete_prefix("#{app}/") }, "files for glibc in an app for musl"
  end
end
