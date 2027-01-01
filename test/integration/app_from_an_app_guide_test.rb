# frozen_string_literal: true

require_relative "../test_helper"
require "open3"
require "rubygems/package"

# What the script of docs/how-to/build-from-an-app.md has Bundler do with the
# gems of an engine.
class AppFromAnAppGuideTest < Minitest::Test
  GUIDE = File.join(File.expand_path("../..", __dir__), "docs", "how-to", "build-from-an-app.md")

  # Ruby has no .gem file of a default gem, such as erb, which irb depends on.
  def test_bundler_locks_an_engines_gem_that_depends_on_a_default_gem
    words = File.read(GUIDE)[/alone \? %w\[([^\]]+)\]/, 1].split
    Dir.mktmpdir do |game|
      write_gem(FileUtils.mkdir_p(File.join(game, "vendor", "cache")).first)
      File.write(File.join(game, "Gemfile"), "source \"https://rubygems.org\"\n\ngem \"page\", \"1.0.0\"\n")
      env = { "BUNDLE_GEMFILE" => nil, "BUNDLE_APP_CONFIG" => nil, "BUNDLE_PATH" => File.join(game, "installed"), "BUNDLE_FROZEN" => nil }

      output, status = Bundler.with_unbundled_env { Open3.capture2e(env, "bundle", *words, chdir: game) }

      assert_predicate status, :success?, output
    end
  end

  private def write_gem(folder)
    spec = Gem::Specification.new("page", "1.0.0") do |gem|
      gem.summary = "A page"
      gem.authors = ["Ada"]
      gem.add_dependency("erb")
    end
    Gem::DefaultUserInteraction.use_ui(Gem::SilentUI.new) { Dir.chdir(folder) { Gem::Package.build(spec, true) } }
  end
end
