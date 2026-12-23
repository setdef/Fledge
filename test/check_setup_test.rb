# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/check_setup"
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

  private def set_up(root) = quietly { CheckSetup.run(root:, command: [*BUNDLE, "install", "--quiet"]) }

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
