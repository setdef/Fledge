# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/extension_notices"
require "json"

# The notices of what is compiled into a Rust gem's extension
# (tasks/extension_notices.rb), from a gem, crates, and a toolchain
# written for each test, with cargo's and rustc's answers.
# test/integration/fledge_app_test.rb holds the real ones to the
# extension of the app it builds.
class ExtensionNoticesTest < Minitest::Test
  def setup
    @dir = File.realpath(Dir.mktmpdir)
    @to = File.join(@dir, "app")
    FileUtils.mkdir_p(@to)
    @packages = [package("reader", "0.6.0", "Apache-2.0", {})]
    @gems = [rust_gem("reader", "0.6.0")]
    file("rust/share/doc/rust/COPYRIGHT-library.html", "<p>the library</p>")
    %w[GCC-exception-3.1 GPL-3.0-or-later MIT].each { |license| file("rust/share/doc/rust/licenses/#{license}.txt", "text of #{license}") }
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def file(path, content)
    full = File.join(@dir, path)
    FileUtils.mkdir_p(File.dirname(full))
    File.write(full, content)
  end

  def package(name, version, license, texts)
    texts.each { |path, content| file("crates/#{name}/#{path}", content) }
    { "id" => "#{name} #{version}", "name" => name, "version" => version, "license" => license }
      .merge("manifest_path" => File.join(@dir, "crates", name, "Cargo.toml"), "source" => "registry+https://github.com/rust-lang/crates.io-index")
  end

  # A gem as RubyGems describes it: what ExtensionNotices reads of one.
  Installed = Data.define(:name, :version, :extensions, :full_gem_path)

  def rust_gem(name, version)
    file("gems/#{name}/ext/#{name}/Cargo.toml", "")
    Installed.new(name:, version:, extensions: ["ext/#{name}/extconf.rb"], full_gem_path: File.join(@dir, "gems", name))
  end

  # Writes the notices for +platform+ of an extension that links the
  # crates +linked+, and returns NOTICES.txt.
  def notices(linked, platform: "x86_64-linux")
    answers = {
      "cargo tree" => (["reader v0.6.0 (/gem/ext)"] + linked).map { |line| "#{line}\n" }.join,
      "cargo metadata" => JSON.generate("workspace_members" => ["reader 0.6.0"], "packages" => @packages),
      "rustc --print" => "#{File.join(@dir, 'rust')}\n",
      "rustc --version" => "rustc 1.2.3 (0123abcde 2015-08-06)\n",
    }
    run = -> (*command) { answers.fetch(command.first(2).join(" ")) }
    ExtensionNotices.new(gems: @gems, platform:, run:).write(@to)
    File.read(File.join(@to, "NOTICES.txt"))
  end

  def test_each_linked_crate_is_listed_with_copies_of_its_texts
    @packages << package("parse", "1.2.0", "MIT/Apache-2.0", { "LICENSE-MIT" => "Ada", "vendored/NOTICE" => "Grace", "src/license.rs" => "code" })
    @packages << package("only_builds", "3.0.0", "MIT", { "LICENSE" => "Alan" })

    text = notices(["parse v1.2.0", "parse v1.2.0 (*)"])

    assert_includes text, "parse 1.2.0\n  License: MIT/Apache-2.0\n  Source: https://crates.io/crates/parse/1.2.0\n  In: reader 0.6.0\n" \
      "  License text: notices/parse-1.2.0/LICENSE-MIT\n  License text: notices/parse-1.2.0/vendored/NOTICE\n"
    assert_equal %w[Ada Grace], %w[LICENSE-MIT vendored/NOTICE].map { |path| File.read(File.join(@to, "notices", "parse-1.2.0", path)) }
    refute_includes text, "only_builds"
    refute_match(/^reader 0\.6\.0\n/, text)
  end

  # A gem is found by the Cargo.toml beside what builds its extension, and
  # a crate that two gems link is listed once, for both.
  def test_every_rust_gem_of_the_app_is_covered_and_no_other
    file("gems/in_c/ext/in_c/extconf.rb", "")
    @gems << Installed.new(name: "in_c", version: "1.0", extensions: ["ext/in_c/extconf.rb"], full_gem_path: File.join(@dir, "gems", "in_c"))
    @gems << Installed.new(name: "plain", version: "1.0", extensions: [], full_gem_path: File.join(@dir, "gems", "plain"))
    @gems << rust_gem("writer", "0.2.0")
    @packages << package("parse", "1.2.0", "MIT", { "LICENSE" => "Ada" })

    text = notices(["parse v1.2.0"])

    assert_includes text, "the projects below: reader 0.6.0, writer 0.2.0.\n"
    assert_equal ["  In: reader 0.6.0, writer 0.2.0"], text.lines(chomp: true).grep(/^  In: /)
    assert_match(/No gem of the app's/, assert_raises(ExtensionNotices::Error) { ExtensionNotices.new(gems: @gems[1, 2], platform: "x86_64-linux") }.message)
  end

  # A crate the gem has a changed copy of comes from no registry.
  def test_a_crate_the_gem_has_a_copy_of_says_so
    @packages << package("bind", "0.9.4", "MIT", { "LICENSE" => "Ada" }).merge("source" => nil)

    assert_includes notices(["bind v0.9.4 (/gem/vendor/bind)"]), "bind/0.9.4\n  In: reader 0.6.0\n  Changed: a gem has a changed copy of its source\n"
  end

  def test_the_standard_library_is_listed_with_its_toolchains_notices
    @packages << package("parse", "1.2.0", "MIT", { "LICENSE" => "Ada" })

    assert_match(%r{^Rust's standard library 1\.2\.3.*\n(?:  .*\n)*  License text: notices/rust-1\.2\.3/COPYRIGHT-library\.html$}, notices(["parse v1.2.0"]))
    assert_equal "<p>the library</p>", File.read(File.join(@to, "notices", "rust-1.2.3", "COPYRIGHT-library.html"))
  end

  # What the C compiler links in differs by platform, as ExtensionNotices
  # says of each.
  def test_what_the_c_compiler_links_in_is_listed_by_platform
    @packages << package("parse", "1.2.0", "MIT", { "LICENSE" => "Ada" })
    listed = Fledge::Platform.names.to_h do |platform|
      text = notices(["parse v1.2.0"], platform:)
      text.scan(/^  License text: (.*)$/).flatten.each { |path| assert_path_exists File.join(@to, path) }
      [platform, ["GCC's", "LLVM's", "The MinGW"].select { |name| text.include?("\n#{name}") }]
    end

    assert_equal [["GCC's"]] * 2, listed.values_at("x86_64-linux-musl", "aarch64-linux-musl")
    assert_equal [["GCC's", "The MinGW"], ["LLVM's", "The MinGW"]], listed.values_at("x64-mingw-ucrt", "aarch64-mingw-ucrt")
    assert_equal %w[aarch64-linux arm64-darwin x86_64-linux], listed.select { |_, names| names.empty? }.keys.sort
  end

  def test_a_crate_that_cant_ship_fails_the_build
    @packages << package("bare", "1.0.0", "MIT", { "README.md" => "" }) << package("weak", "1.0.0", "MPL-2.0", { "LICENSE" => "x" })

    assert_match(/The crate bare 1\.0\.0, in reader 0\.6\.0, has no license file/, assert_raises(ExtensionNotices::Error) { notices(["bare v1.0.0"]) }.message)
    assert_match(/weak 1\.0\.0, in reader 0\.6\.0, is under MPL-2\.0/, assert_raises(ExtensionNotices::Error) { notices(["weak v1.0.0"]) }.message)
  end

  def test_a_toolchain_without_the_librarys_notices_fails_the_build
    @packages << package("parse", "1.2.0", "MIT", { "LICENSE" => "Ada" })
    File.delete(File.join(@dir, "rust", "share", "doc", "rust", "COPYRIGHT-library.html"))

    assert_match(/no COPYRIGHT-library\.html/, assert_raises(ExtensionNotices::Error) { notices(["parse v1.2.0"]) }.message)
  end
end
