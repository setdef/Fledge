# frozen_string_literal: true

require "yaml"
require_relative "test_helper"
require_relative "../tasks/pin_watch"

# The pages that tell a developer to install Fledge's Bundler give the
# version the pin of Outfit's rubies records (bundler in
# runtime/sources.yml), wherever they give one. A page that names another
# misleads a developer into shipping two Bundlers in the app, as the pages
# did when Outfit's rubies carried 4.1.2 and they said 4.1.1 (issue 412).
class BundlerPagesTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def bundled = PinWatch::SourceRevision.from(upstreams.dig("watched", "outfit")).bundler

  def recorded = YAML.safe_load_file(File.join(ROOT, "runtime/sources.yml")).dig("outfit-ruby-source", "bundler")

  def upstreams = YAML.safe_load_file(File.join(ROOT, "runtime/upstreams.yml"))

  def page(path) = File.read(File.join(ROOT, path))

  def test_the_pages_give_no_version_of_bundler_but_the_recorded_one
    refute_nil recorded
    bundled.pages.each do |path|
      given = bundled.versions_in(page(path))

      refute_empty given, "#{path} gives no version of Bundler"
      assert_equal [recorded], given.uniq, "#{path} gives a Bundler other than the #{recorded} of Outfit's rubies"
    end
  end

  def test_a_line_that_names_bundler_with_another_version_is_found
    assert_equal %w[4.1.1 0.19.1], bundled.versions_in("Bundler 4.1.1, in every Fledge 0.19.1 runtime\nRuby 4.1.0 and `bundle _4.1.1_`\n").values_at(0, 1)
    assert_equal %w[4.1.0.beta2], bundled.versions_in("BUNDLED WITH 4.1.0.beta2.\n")
    assert_empty bundled.versions_in("fledge 0.24.0\nRuby 4.1.0\n")
  end

  # A page that has a developer install a Bundler, and is left off the
  # list, would go stale at the next move.
  def test_no_other_page_has_a_developer_install_a_version_of_bundler
    installs = /bundler -v \d|bundle _\d|BUNDLED WITH \d/
    pages = Dir.glob(%w[README.* docs/**/*.md], base: ROOT).grep_v(%r{\Adocs/contributors/}) - bundled.pages

    assert_empty pages.select { |path| page(path).match?(installs) }
  end
end
