# frozen_string_literal: true

require "json"
require_relative "test_helper"
require_relative "../tasks/pin_watch"

# The source of the Ruby that a release of Outfit's rubies was built
# from, which runtime/upstreams.yml's source names and a move of the
# pin keeps beside the release's files.
class PinWatchSourceRevisionTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def source
    PinWatch::SourceRevision.from(YAML.safe_load_file(File.join(ROOT, "runtime/upstreams.yml")).dig("watched", "outfit"))
  end

  def sbom(*versions)
    JSON.generate("packages" => versions.map { |version| { "name" => "Ruby, with the third-party code its LEGAL lists", "versionInfo" => version } })
  end

  def test_an_upstream_with_no_source_has_none
    assert_nil PinWatch::SourceRevision.from({ "pins" => ["libffi"] })
  end

  def test_the_revision_is_the_one_the_sbom_gives_its_package_for_ruby
    body = JSON.generate("packages" => [
      { "name" => "OpenSSL", "versionInfo" => "9.9.9 (abcdef0)" },
      { "name" => "Ruby, with the third-party code its LEGAL lists (Onigmo, and others)", "versionInfo" => "4.1.0-dev (8e92f5f0cb)" },
])

    assert_equal "8e92f5f0cb", source.revision(body)
  end

  def test_an_sbom_with_two_revisions_or_none_names_no_revision
    assert_includes assert_raises(PinWatch::Error) { source.revision(sbom("4.1.0-dev (aaaaaaa)", "4.1.0-dev (bbbbbbb)"), "its.spdx.json") }.message,
      "its.spdx.json names 2 revisions of Ruby, not one"
    assert_includes assert_raises(PinWatch::Error) { source.revision(sbom("4.1.0")) }.message, "names 0 revisions"
  end

  def test_a_file_that_is_no_sbom_names_no_revision
    assert_includes assert_raises(PinWatch::Error) { source.revision("Not Found", "its.spdx.json") }.message, "its.spdx.json is no SBOM"
    assert_includes assert_raises(PinWatch::Error) { source.revision("{}") }.message, "is no SBOM"
  end

  def test_an_sbom_that_cant_be_read_lists_no_gems_for_the_lockfiles
    error = assert_raises(PinWatch::Error) { source.lockfiles.carried({ "its.spdx.json" => "Not Found" }) }

    assert_includes error.message, "its.spdx.json is no SBOM"
  end

  def test_a_record_of_a_release_that_cant_be_read_is_refused
    error = assert_raises(PinWatch::Error) { source.lockfiles.release("Not Found", "its.json") }

    assert_includes error.message, "its.json is no record of a release"
  end

  def test_the_archive_is_the_revisions_source_as_github_archives_it
    assert_equal "https://github.com/ruby/ruby/archive/8e92f5f0cb.tar.gz", source.archive_url("8e92f5f0cb")
  end

  def bundled = source.bundler

  def packages(*named) = JSON.generate("packages" => named.map { |name, version| { "name" => name, "versionInfo" => version } })

  def test_the_bundler_is_the_version_the_sbom_lists_for_its_default_gem
    body = packages(["bundler-audit (bundled gem)", "0.9.2"], ["bundler (default gem)", "4.1.2"], ["rake (bundled gem)", "13.3.1"])

    assert_equal "4.1.2", bundled.version(body)
  end

  def test_an_sbom_with_two_versions_of_bundler_or_none_names_no_bundler
    assert_includes assert_raises(PinWatch::Error) { bundled.version(packages(["bundler (default gem)", "4.1.1"], ["bundler (default gem)", "4.1.2"]), "its.spdx.json") }.message,
      "its.spdx.json lists 2 versions of Bundler, not one"
    assert_includes assert_raises(PinWatch::Error) { bundled.version(packages(["rake (bundled gem)", "13.3.1"])) }.message, "lists 0 versions"
    assert_includes assert_raises(PinWatch::Error) { bundled.version("Not Found", "its.spdx.json") }.message, "its.spdx.json is no SBOM"
  end

  def test_a_move_writes_the_version_on_the_lines_that_name_bundler_and_nothing_else
    page = "Install Bundler 4.1.1, in Fledge 0.19.1.\n$ bundle _4.1.1_ install\nRuby 4.1.1\nBUNDLED WITH 4.1.1\n"

    assert_equal "Install Bundler 4.1.2, in Fledge 0.19.1.\n$ bundle _4.1.2_ install\nRuby 4.1.1\nBUNDLED WITH 4.1.2\n", bundled.moved(page, "4.1.1", "4.1.2")
  end

  def test_the_sboms_are_those_of_every_kind_of_runtime_of_every_platform_of_the_pin
    sources = {
"outfit" => {
"platforms" => {
      "macos" => { "default" => { "sbom" => { "url" => "a.json" }, "url" => "a.tar.gz" } },
      "linux" => { "default" => { "sbom" => { "url" => "b.json" } }, "optin" => { "sbom" => { "url" => "b2.json" } } },
      "android" => { "default" => { "url" => "c.tar.gz" } },
    },
},
}

    assert_equal %w[a.json b.json b2.json], source.sboms(sources)
  end

  def test_the_files_a_pin_takes_from_a_release_are_only_those_the_release_names
    files = PinWatch::FileSet.from("files" => '\Aruby-(?<ruby>[^.]+)\.(?<role>.+)\z')
    sources = { "outfit" => { "url" => "https://example.test/ruby-4.1.0.macos.tar.gz" }, "outfit-ruby-source" => { "url" => "https://example.test/8e92f5f0cb.tar.gz" } }

    assert_equal ["ruby-4.1.0.macos.tar.gz"], files.held(sources, %w[outfit outfit-ruby-source])
  end
end
