# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# Every GitHub Release carries the .gem built from its tag, for a developer
# to install when RubyGems.org is down.
class WorkflowReleaseGemTest < Minitest::Test
  CI = File.expand_path("../.github/workflows/ci.yml", __dir__)

  def test_each_release_builds_the_gem_and_gathers_it_with_the_other_files
    steps = YAML.safe_load_file(CI, aliases: true).dig("jobs", "release-files", "steps")
    run = steps.map { |step| step["run"].to_s }.find { |each| each.include?("gem build fledge.gemspec") }

    refute_nil run
    assert_includes run, 'ruby tasks/release_files.rb "$RUNNER_TEMP/runtimes" "$RUNNER_TEMP/fledge-$version.gem"'
  end
end
