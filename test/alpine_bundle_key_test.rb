# frozen_string_literal: true

require_relative "test_helper"
require "open3"
require "rbconfig"
require "tmpdir"
require "yaml"

# What the bundle installed in Alpine is cached under
# (.github/scripts/alpine_bundle_key.rb), run in a checkout of the test's
# own.
class AlpineBundleKeyTest < Minitest::Test
  SCRIPT = ".github/scripts/alpine_bundle_key.rb"
  SOURCES = { "images" => { "alpine-ruby" => { "image" => "ruby:1" } }, "alpine-packages" => { "gcc" => "15", "rust" => "1.9" }, "outfit" => { "version" => "1" } }.freeze

  def test_the_digest_changes_with_the_image_a_package_and_a_gem_and_with_no_other_pin
    first = digest

    assert_match(/\Adigest=\h{64}\n\z/, first)
    assert_equal first, digest({ "outfit" => { "version" => "2" } })
    refute_equal first, digest({ "images" => { "alpine-ruby" => { "image" => "ruby:2" } } })
    refute_equal first, digest({ "alpine-packages" => { "gcc" => "16", "rust" => "1.9" } })
    refute_equal first, digest(lockfile: "rake (13.4.3)")
  end

  private def digest(change = {}, lockfile: "rake (13.4.2)")
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p([File.join(dir, "runtime"), File.join(dir, File.dirname(SCRIPT))])
      FileUtils.cp(File.expand_path("../#{SCRIPT}", __dir__), File.join(dir, SCRIPT))
      File.write(File.join(dir, "runtime", "sources.yml"), YAML.dump(SOURCES.merge(change)))
      File.write(File.join(dir, "Gemfile.lock"), lockfile)
      out, status = Open3.capture2(RbConfig.ruby, File.join(dir, SCRIPT))
      assert_predicate status, :success?
      out
    end
  end
end
