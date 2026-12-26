# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/gems"
require "open3"

# What Cargo leaves in a gem's folder of a crate with a procedural macro and
# build scripts, and what of it an app gets (Fledge::NativeBuild::CargoHost).
# The names of its folders and files change with Cargo, so this runs Cargo. It
# skips without the Rust that mise.toml pins, unless FLEDGE_REQUIRE_RUST is
# set, since a runner's other Rust may have no linker.
class CargoHostTest < Minitest::Test
  # The Rust mise.toml pins.
  RUST = File.read(File.expand_path("../../mise.toml", __dir__))[/^rust = \[\n  \{ version = "([^"]+)"/, 1]

  # A crate whose build script makes a library, as one that builds a C library
  # does, and the macro's crate, which is built by name too, as a workspace's
  # members are.
  FILES = {
    "ext/shout/Cargo.toml" => <<~TOML,
      [package]
      name = "shout"
      version = "1.0.0"
      edition = "2021"

      [lib]
      crate-type = ["cdylib"]

      [dependencies]
      macros = { path = "macros" }

      [workspace]
      members = ["macros"]
    TOML
    "ext/shout/build.rs" => <<~RUST,
      fn main() {
          let folder = std::env::var("OUT_DIR").unwrap();
          std::fs::write(format!("{folder}/libhelper.so"), "a library").unwrap();
      }
    RUST
    "ext/shout/src/lib.rs" => <<~RUST,
      macros::nothing!();

      #[no_mangle]
      pub extern "C" fn shout() {}
    RUST
    "ext/shout/macros/Cargo.toml" => <<~TOML,
      [package]
      name = "macros"
      version = "1.0.0"
      edition = "2021"

      [lib]
      proc-macro = true
    TOML
    "ext/shout/macros/build.rs" => "fn main() {}\n",
    "ext/shout/macros/src/lib.rs" => <<~RUST,
      use proc_macro::TokenStream;

      #[proc_macro]
      pub fn nothing(_: TokenStream) -> TokenStream {
          TokenStream::new()
      }
    RUST
    "ext/shout/extconf.rb" => "",
  }.freeze

  def setup
    @dir = Dir.mktmpdir
    @package = Fledge::GemPackage.new(FakeGem.build(@dir, "shout", "1.0.0", files: FILES, extensions: ["ext/shout/extconf.rb"]).path)
    @gem_dir = File.join(@dir, "gems", "shout-1.0.0")
    FILES.each do |path, content|
      FileUtils.mkdir_p(File.dirname(File.join(@gem_dir, path)))
      File.binwrite(File.join(@gem_dir, path), content)
    end
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # Rust's name for this computer.
  def host
    said = Open3.capture2("cargo", "-vV").first
    said.start_with?("cargo #{RUST} ") ? said[/^host: (\S+)$/, 1] : lacking
  rescue SystemCallError
    lacking
  end

  def lacking
    message = "no cargo #{RUST} on PATH, the Rust mise.toml pins"
    flunk message if ENV["FLEDGE_REQUIRE_RUST"]
    skip message
  end

  def cargo(*)
    env = { "CARGO_BUILD_TARGET" => nil, "CARGO_TARGET_DIR" => nil, "RUSTFLAGS" => nil }
    said, status = Open3.capture2e(env, "cargo", "build", "--offline", "--release", "--workspace", *, chdir: File.join(@gem_dir, "ext/shout"))
    assert_predicate status, :success?, said
  end

  # What the build left that ships, by its path in Cargo's target folder.
  def shipped(**)
    Fledge::NativeBuild::BuiltFiles.of(@package, @gem_dir, **).map { |entry| entry.path.delete_prefix("ext/shout/target/") }
  end

  # The macro's libraries and the build scripts among +paths+.
  def not_the_apps(paths)
    paths.grep_v(%r{/\.?fingerprint/}).grep(%r{/build[-_]script[-_][^/]*\z|macros[^./]*\.(?:so|dylib|dll)\z})
  end

  def test_an_app_for_a_target_has_only_what_cargo_built_for_it
    target = host
    cargo("--target", target)

    paths = shipped(cross: true)

    assert_empty paths.grep(%r{\Arelease/})
    refute_empty paths.grep(%r{/release/(?:lib)?shout\.\w+\z})
    refute_empty paths.grep(%r{/build/.+/libhelper\.so\z})
    assert_empty not_the_apps(shipped(cross: true, whole: true))
  end

  def test_an_app_for_this_computer_has_no_macro_and_no_build_script
    host
    cargo

    paths = shipped

    refute_empty paths.grep(%r{\Arelease/(?:lib)?shout\.\w+\z})
    refute_empty paths.grep(%r{/build/.+/libhelper\.so\z})
    assert_empty not_the_apps(paths)
    assert_empty not_the_apps(shipped(whole: true))
  end
end
