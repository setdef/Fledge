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

  def test_the_archive_is_the_revisions_source_as_github_archives_it
    assert_equal "https://github.com/ruby/ruby/archive/8e92f5f0cb.tar.gz", source.archive_url("8e92f5f0cb")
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
