# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# The tools mise installs for a contributor from mise.toml (mise run setup).
# Each is pinned by SHA-256.
class ContributorToolsTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  # Each platform mise.toml installs pym's gem on, by mise's name, with the
  # platform in the gem's name.
  PYM_PLATFORMS = {
"linux-x64" => "x86_64-linux",
"linux-arm64" => "aarch64-linux",
"macos-arm64" => "arm64-darwin",
"windows-x64" => "x64-mingw-ucrt",
"windows-arm64" => "aarch64-mingw-ucrt",
}.freeze

  # Each platform mise.toml installs Outfit's ruby on, by mise's name, with
  # the platform of runtime/sources.yml's outfit pin whose default ruby it
  # is.
  OUTFIT_PLATFORMS = {
"linux-x64" => "x86_64-linux",
"linux-arm64" => "aarch64-linux",
"macos-arm64" => "arm64-darwin",
"windows-x64" => "x64-mingw-ucrt",
"windows-arm64" => "aarch64-mingw-ucrt",
}.freeze

  def mise_toml = File.read(File.join(ROOT, "mise.toml"))
  def sources = YAML.safe_load_file(File.join(ROOT, "runtime", "sources.yml"))

  # The pin watch's move of outfit rewrites mise.toml's ruby by replacing
  # each URL and SHA-256 of sources.yml's with the new one, so the two
  # name the same files, and the move fails on a version mise.toml
  # doesn't give.
  def test_mise_installs_the_runtimes_ruby
    table = mise_toml[/^\[tools\."http:outfit-ruby"\]\n(?:[^\[\n].*\n)+/]
    outfit = sources.fetch("outfit")

    refute_nil table
    assert_includes table, %(version = "#{outfit.fetch('version')}"\n)
    assert_includes table, %(os = ["linux", "macos/arm64", "windows"]\n)
    OUTFIT_PLATFORMS.each do |mise, platform|
      ruby = outfit.dig("platforms", platform, "default")

      assert_includes table, %(platforms.#{mise} = { url = "#{ruby.fetch('url')}", checksum = "sha256:#{ruby.fetch('sha256')}" }), mise
    end
  end

  def ci_pins = YAML.safe_load_file(File.join(ROOT, ".config", "ci-pins.yml"))

  # The pin watch moves pym's pin in .config/ci-pins.yml, and mise.toml
  # installs the same release, by the same URL and SHA-256 for each gem.
  def test_mise_installs_the_pym_ci_pins_pins
    pin = ci_pins.fetch("pym")

    assert_includes mise_toml, %([tools."http:pym"]\nversion = "#{pin.fetch('version')}"\n)
    assert_equal PYM_PLATFORMS.values.sort, pin.fetch("hosts").keys.sort
    PYM_PLATFORMS.each do |platform, host|
      assert_includes mise_toml,
        %(platforms.#{platform} = { url = "#{pin.dig('hosts', host, 'url')}", checksum = "sha256:#{pin.dig('hosts', host, 'sha256')}" }\n)
    end
  end

  def test_the_pin_watch_moves_mise_tomls_pym_with_ci_pins
    patterns = YAML.safe_load_file(File.join(ROOT, "runtime", "upstreams.yml")).dig("watched", "pym", "also", "mise.toml")

    assert_equal [ci_pins.dig("pym", "version")], patterns.map { |pattern| mise_toml[Regexp.new(pattern), :version] }
  end

  # Every file mise.toml names by URL is pinned by SHA-256.
  def test_every_download_mise_toml_names_is_pinned_by_sha256
    downloads = mise_toml.lines.grep(/\burl = "/)

    refute_empty downloads
    downloads.each { |line| assert_match(/checksum = "sha256:\h{64}"/, line) }
  end

  # The licensing page's tests read compiled files with LLVM's tools, as
  # CI's x86_64 Linux leg does with the llvm-mingw runtime/sources.yml
  # pins. mise installs that release on each Mac and Linux computer, from
  # the same URL and SHA-256 as the pin, and the pin watch moves both.
  def test_mise_installs_the_llvm_mingw_runtime_sources_pins_on_macos_and_linux
    pin = sources.fetch("llvm-mingw")
    hosts = { "linux-x64" => "x86_64-linux", "linux-arm64" => "aarch64-linux", "macos-arm64" => "arm64-darwin", "macos-x64" => "arm64-darwin" }

    assert_includes mise_toml, %([tools."http:llvm-mingw"]\nversion = "#{pin.fetch('version')}"\nos = ["linux", "macos"]\n)
    hosts.each do |platform, host|
      line = mise_toml[/^platforms\.#{platform} = \{ url = "[^"]*llvm-mingw[^"]*".*$/] or flunk "no llvm-mingw for #{platform}"

      assert_includes line, %(url = "#{pin.dig('hosts', host, 'url')}", checksum = "sha256:#{pin.dig('hosts', host, 'sha256')}", bin_path = "include", strip_components = 1 })
    end
  end

  def test_the_pin_watch_moves_mise_tomls_llvm_mingw_with_runtime_sources
    patterns = YAML.safe_load_file(File.join(ROOT, "runtime", "upstreams.yml")).dig("watched", "llvm-mingw", "also", "mise.toml")

    assert_equal [sources.dig("llvm-mingw", "version")], patterns.map { |pattern| mise_toml[Regexp.new(pattern), :version] }
  end

  def android_toml = File.read(File.join(ROOT, "mise.android.toml"))

  # The Android tools mise installs with MISE_ENV=android, from Google's
  # and Adoptium's own downloads, are pinned by SHA-256 too.
  def test_every_download_mise_android_toml_names_is_pinned_by_sha256
    downloads = android_toml.lines.grep(/\burl = "/)

    refute_empty downloads
    downloads.each { |line| assert_match(/checksum = "sha256:\h{64}"/, line) }
  end

  # mise run setup installs the tools mise.toml pins, naming no tool, so
  # that with MISE_ENV=android on x86-64 Linux it installs every tool this
  # file pins (ten, when the issue 14 run installed them from nothing on
  # 2026-11-23): each is for linux/x64 alone and has its download for it,
  # so no tool is skipped there, and none is installed elsewhere.
  def test_every_tool_mise_android_toml_pins_installs_on_x86_64_linux_and_only_there
    sections = android_toml.split(/^(?=\[tools\.")/).drop(1)

    refute_empty sections
    sections.each do |section|
      name = section[/\A\[tools\."([^"]+)"\]/, 1]

      assert_includes section, %(os = ["linux/x64"]), "#{name} would install beyond x86-64 Linux"
      assert_match(%r{^platforms\.linux-x64 = \{ url = "https://}, section, "#{name} has no download for x86-64 Linux")
    end
  end

  # fledge android project compiles a gem's extension with the very NDK the
  # Android runtime is built with, as CI's x86_64 Linux leg installs it.
  def test_mise_installs_for_android_the_ndk_the_android_runtime_is_built_with
    pin = sources.dig("mobile", "ndk", "hosts", "x86_64-linux")

    assert_includes android_toml, %(platforms.linux-x64 = { url = "#{pin.fetch('url')}", checksum = "sha256:#{pin.fetch('sha256')}" }\n)
  end

  # bin/android-sdk lays out every Android package mise.android.toml pins
  # as one SDK, and no package it does not pin.
  def test_bin_android_sdk_lays_out_every_android_package_mise_installs
    pinned = android_toml.scan(/^\[tools\."(http:android-(?!ndk)[\w-]+)"\]$/).flatten
    laid_out = File.read(File.join(ROOT, "bin", "android-sdk")).scan(/^link (http:android-[\w-]+) /).flatten

    refute_empty pinned
    assert_equal pinned.sort, laid_out.sort
  end

  # The Rust a contributor's mise installs is the release runtime/sources.yml
  # pins, with the standard library of every phone target on Linux and
  # macOS, which a Rust gem's extension is compiled for
  # (MobileExtensions::Rust). On Windows the toolchain's name carries
  # Rust's GNU target for the processor, as Outfit's MinGW Ruby needs.
  def test_mise_installs_the_pinned_rust_with_every_phone_target_and_windows_gnu_hosts
    rust = sources.dig("rust", "version")
    entries = mise_toml[/^rust = \[\n(.*?)^\]\n/m, 1] or flunk "mise.toml installs no Rust"
    targets = Fledge::MobileExtensions::Rust::TRIPLES.values.join(",")

    assert_equal [
      %(  { version = "#{rust}", profile = "minimal", targets = "#{targets}", os = ["linux", "macos"] },\n),
      %(  { version = "#{rust}-x86_64-pc-windows-gnu", profile = "minimal", os = ["windows/x64"] },\n),
      %(  { version = "#{rust}-aarch64-pc-windows-gnullvm", profile = "minimal", os = ["windows/arm64"] },\n),
    ], entries.lines
  end

  # Every leg that needs Rust takes it from mise.toml, by naming rust to
  # the mise whose pin is at least the one that installs only the entries
  # of a tool that suit its system, which min_version holds; no action
  # installs a toolchain beside it.
  def test_every_leg_takes_its_rust_from_mise_toml
    ci = YAML.safe_load_file(File.join(ROOT, ".github", "workflows", "ci.yml"), aliases: true)
    legs = ci.dig("jobs", "check", "strategy", "matrix", "include")
    named = legs.reject { |leg| leg.fetch("mise").empty? }

    named.each { |leg| assert_includes leg.fetch("mise").split, "rust", leg.fetch("leg") if leg["system"] == "Windows" }
    refute(ci.dig("jobs", "check", "steps").any? { |step| step["uses"].to_s.start_with?("dtolnay/rust-toolchain@") })
    assert_includes legs.find { |leg| leg.fetch("leg") == "windows-x64" }.fetch("mise").split, "http:llvm"
  end

  # XcodeGen writes the Xcode project fledge ios project makes, which the
  # iOS integration tests build. On a Mac, Apple silicon or Intel, mise
  # installs the release CI installs, by runtime/sources.yml's URL and
  # SHA-256, and puts the bin/ folder of its archive on PATH.
  def test_mise_installs_on_macos_the_xcodegen_ci_installs
    pin = sources.dig("mobile", "xcodegen")

    assert_includes mise_toml, %([tools."http:xcodegen"]\nversion = "#{pin.fetch('version')}"\nos = ["macos"]\n)
    %w[macos-arm64 macos-x64].each do |platform|
      line = %(platforms.#{platform} = { url = "#{pin.fetch('url')}", checksum = "sha256:#{pin.fetch('sha256')}", bin_path = "xcodegen/bin" }\n)

      assert_includes mise_toml, line
    end
  end

  # test/fixtures/cmake_phone's extconf.rb needs CMake 3.21 or later, which
  # a stock Mac or Linux computer lacks and CI's runner images happen to
  # have, and examples/lota_pop's Lota builds with CMake on Windows too.
  # mise installs Kitware's release on each, by its SHA-256, and puts the
  # folder that holds cmake first on PATH.
  def test_mise_installs_on_every_desktop_the_cmake_cmake_phone_and_pop_need
    section = mise_toml[/^\[tools\."http:cmake"\]\n(?:(?!\n\n).)*/m] or flunk "mise.toml pins no CMake"
    version = section[/^version = "(\d+)\.(\d+)\.\d+"$/, 0] or flunk "no version"
    major, minor = section.match(/^version = "(\d+)\.(\d+)\./).captures.map(&:to_i)

    assert_includes section, %(os = ["linux", "macos", "windows"])
    assert_operator([major, minor] <=> [3, 21], :>=, 0, version)
    %w[linux-x64 linux-arm64 macos-arm64 macos-x64 windows-x64 windows-arm64].each do |platform|
      line = section.lines.grep(/^platforms\.#{platform} = /).first or flunk "no CMake for #{platform}"

      assert_match(%r{url = "https://github\.com/Kitware/CMake/releases/download/v[\d.]+/cmake-[\d.]+-[\w.-]+\.(?:tar\.gz|zip)"}, line)
      assert_match(/checksum = "sha256:\h{64}"/, line)
      assert_match(%r{bin_path = "(?:bin|CMake\.app/Contents/bin)", strip_components = 1 \}$}, line)
    end
    refute_includes android_toml, "http:cmake"
  end

  # mise.toml's min_version names the oldest mise that reads it, the one
  # whose mise install and mise exec trust it on a computer that has
  # never run mise in this folder. Every mise CI pins satisfies it, or
  # CI would refuse the file a contributor is told to use.
  def test_every_mise_ci_pins_is_at_least_the_one_mise_toml_asks_for
    minimum = mise_toml[/^min_version = "([\d.]+)"$/, 1]
    refute_nil minimum, "mise.toml names no min_version"
    pins = Dir[File.join(ROOT, ".github", "workflows", "*.yml")].flat_map do |workflow|
      File.read(workflow).scan(%r{jdx/mise-action@.*\n(?:(?!\s*- ).*\n){0,6}?\s+version: ([\d.]+)$}).flatten
    end
    refute_empty pins
    pins.each { |pin| assert_operator Gem::Version.new(pin), :>=, Gem::Version.new(minimum) }
  end
end
