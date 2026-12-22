# frozen_string_literal: true

require_relative "test_helper"
require "rbconfig"
require "fledge/cli/bundle_command"

# fledge bundle: the Bundler of the Ruby that runs fledge, which in the
# fledge app is the app's, given the words after bundle, with what it
# installs kept out of that app.
class BundleCommandTest < Minitest::Test
  # A Kernel that keeps what it was asked to become.
  class Asked
    attr_reader :command, :options

    def exec(*command, **options)
      @command = command
      @options = options
      0
    end
  end

  # The environment and command fledge bundle +words+ becomes, for a
  # person whose environment is +env+, or else this process's.
  def runs(words, env = nil)
    kernel = Asked.new
    command = env ? Fledge::CLI::BundleCommand.new(env:, kernel:) : Fledge::CLI::BundleCommand.new(kernel:)
    command.call(words)
    assert_equal({ unsetenv_others: true }, kernel.options)
    kernel.command
  end

  def test_the_words_go_to_this_rubys_bundle_as_they_are
    words = ["lock", "--add-platform", "ruby", "--help", "--", "", "a b"]

    _, *command = runs(words, {})

    assert_equal [RbConfig.ruby, File.join(RbConfig::CONFIG["bindir"], "bundle"), *words], command
  end

  def test_gems_are_installed_in_fledges_cache_and_looked_for_nowhere_else
    env, = runs(["install"], { "XDG_CACHE_HOME" => "/cache", "GEM_HOME" => "/mine", "GEM_PATH" => "/mine" })

    home = File.join(File.expand_path("/cache"), "fledge", "bundle", "#{Gem.ruby_api_version}-#{Gem::Platform.local}")
    assert_equal [home, home], env.values_at("GEM_HOME", "GEM_PATH")
  end

  def test_the_cache_is_in_the_home_folder_when_none_is_named
    env, = runs(["lock"], {})

    assert env.fetch("GEM_HOME").start_with?(File.join(Dir.home, ".cache", "fledge", "bundle", "")), env["GEM_HOME"]
  end

  # fledge runs under its app's Bundler, whose variables aren't the
  # person's.
  def test_the_persons_environment_is_the_one_before_fledges_bundler
    env, = runs(["lock"])

    refute env.key?("RUBYOPT")
    assert_equal Bundler.original_env.fetch("PATH"), env.fetch("PATH")
  end

  # As for every Ruby fledge starts, the settings of another Ruby stay
  # behind, and Bundler's own, such as a gem server's login, go on.
  def test_another_rubys_settings_are_not_passed_on
    others = %w[RUBYOPT RubyLib GEMRC GEM_SPEC_CACHE].to_h { |name| [name, "/mine"] }
    kept = %w[BUNDLE_GEMFILE BUNDLE_GEMS__EXAMPLE__COM PATH].to_h { |name| [name, "yours"] }

    env, = runs(["lock"], others.merge(kept))

    assert_equal %w[BUNDLE_GEMFILE BUNDLE_GEMS__EXAMPLE__COM GEM_HOME GEM_PATH PATH], env.keys.sort
  end

  # Only a name's start tells another Ruby's variable, but for GEMRC, which
  # is the whole name: Bundler's mirror of RubyGems passes.
  def test_a_variable_that_only_holds_one_of_their_names_is_passed_on
    kept = %w[BUNDLE_MIRROR__HTTPS://RUBYGEMS__ORG/ MY_GEM_TOKEN GEMRC_PATH].to_h { |name| [name, "yours"] }

    env, = runs(["lock"], kept)

    assert_equal kept, env.slice(*kept.keys)
  end
end
