# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/check_setup"
require_relative "../tasks/check_time"
require "stringio"
require "bundler"
require "rbconfig"

# What bin/check's setup does with a Gemfile.lock (tasks/check_setup.rb),
# with a real bundle install in the place of mise run setup, in a project
# of two gems that are folders in it, so that nothing is fetched.
class CheckSetupTest < Minitest::Test
  BUNDLE = [RbConfig.ruby, "-S", "bundle"].freeze
  GEMS = %w[alpha beta].freeze

  def test_a_lockfile_as_bundler_writes_it_passes
    in_project { |root| assert set_up(root) }
  end

  def test_a_lockfile_bundler_would_write_another_way_fails_and_stays_as_it_was
    in_project do |root|
      lockfile = File.join(root, "Gemfile.lock")
      reordered = File.read(lockfile).sub(/(    alpha \S+\n)(    beta \S+\n)/, "\\2\\1")
      File.write(lockfile, reordered)

      refute set_up(root)
      assert_equal reordered, File.read(lockfile)
    end
  end

  # A setup that has nothing to install is part of the check's time.
  def test_setup_that_finds_everything_installed_counts_and_says_nothing
    time, out = setup_with(installs: false)

    assert_in_delta CheckTime::LIMIT - CheckTime::STOPPING - 20, time.left
    assert_empty out.string
  end

  def test_setup_with_something_to_install_says_so_and_its_time_is_not_counted
    time, out = setup_with(installs: true)

    assert_in_delta CheckTime::LIMIT - CheckTime::STOPPING, time.left
    assert_equal "Setup has tools or gems to install: the check's 60 seconds start once it has.\n", out.string
  end

  # Ended when the time runs out, as any step of the check is.
  def test_setup_still_running_when_the_time_runs_out_is_ended
    time = CheckTime.new(env: {}, clock: -> { 0.0 })
    time.define_singleton_method(:left) { 0.05 }

    assert_nil CheckSetup.run(root: Dir.pwd, time:, command: [RbConfig.ruby, "-e", "sleep"], installs: -> { false }, out: StringIO.new)
  end

  def test_setup_has_something_to_install_when_mise_lists_a_missing_tool_or_bundler_a_missing_gem
    silent = [RbConfig.ruby, "-e", ""]
    listing = [RbConfig.ruby, "-e", "puts 'ruby 4.1.0 (missing)'"]
    failing = [RbConfig.ruby, "-e", "exit 1"]

    refute CheckSetup.installs?(root: Dir.pwd, tools: silent, gems: silent)
    assert CheckSetup.installs?(root: Dir.pwd, tools: listing, gems: silent)
    assert CheckSetup.installs?(root: Dir.pwd, tools: silent, gems: failing)
  end

  # What a setup of 20 seconds leaves of the check's time, and what it
  # printed.
  private def setup_with(installs:)
    now = 0.0
    time = CheckTime.new(env: {}, clock: -> { now })
    out = StringIO.new
    # The clock moves 20 seconds while setup runs: once setup has said
    # whether it installs.
    passed = CheckSetup.run(root: Dir.pwd, time:, command: [RbConfig.ruby, "-e", ""], out:, installs: -> { installs.tap { now += 20 } })

    assert passed
    [time, out]
  end

  private def set_up(root)
    time = CheckTime.new(env: {})
    quietly { CheckSetup.run(root:, time:, command: [*BUNDLE, "install", "--quiet"], installs: -> { false }, out: StringIO.new) }
  end

  # A project whose Gemfile.lock is as Bundler writes it.
  private def in_project
    Dir.mktmpdir("check-setup") do |root|
      GEMS.each { |name| write_gem(root, name) }
      File.write(File.join(root, "Gemfile"), "path \"gems\" do\n#{GEMS.map { |name| "  gem \"#{name}\"\n" }.join}end\n")
      assert quietly { system({ "BUNDLE_FROZEN" => "false" }, *BUNDLE, "lock", "--local", chdir: root) }
      yield root
    end
  end

  # What the block answers, run outside this test's bundle, its output kept
  # to itself.
  private def quietly(&)
    passed = nil
    capture_subprocess_io { passed = Bundler.with_unbundled_env(&) }
    passed
  end

  private def write_gem(root, name)
    folder = File.join(root, "gems", name)
    FileUtils.mkdir_p(folder)
    File.write(File.join(folder, "#{name}.gemspec"), <<~RUBY)
      Gem::Specification.new do |spec|
        spec.name = "#{name}"
        spec.version = "1.0.0"
        spec.summary = "A gem of a test"
        spec.authors = ["A test"]
      end
    RUBY
  end
end
