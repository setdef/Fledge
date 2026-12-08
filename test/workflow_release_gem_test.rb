# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# Every GitHub Release carries the .gem built from its tag, for a developer
# to install when RubyGems.org is down.
class WorkflowReleaseGemTest < Minitest::Test
  WORKFLOW = File.expand_path("../.github/workflows/release.yml", __dir__)
  CI = File.expand_path("../.github/workflows/ci.yml", __dir__)

  def jobs = YAML.safe_load_file(WORKFLOW, aliases: true).fetch("jobs")

  def test_each_release_builds_the_gem_and_gathers_it_with_the_other_files
    [YAML.safe_load_file(CI, aliases: true).fetch("jobs").fetch("release-files"), jobs.fetch("check")].each do |job|
      run = job.fetch("steps").map { |step| step["run"].to_s }.find { |each| each.include?("gem build fledge.gemspec") }

      refute_nil run
      assert_match(%r{ruby tasks/release_files\.rb "\$RUNNER_TEMP/runtimes" "\$RUNNER_TEMP/fledge-\$(VERSION|version)\.gem"}, run)
    end
  end

  def test_the_publish_job_needs_the_gem_named_for_the_version
    create = jobs.fetch("release").fetch("steps").find { |step| step["run"].to_s.include?("gh release create") }

    assert_includes create.fetch("run"), 'test -f "release/fledge-$VERSION.gem"'
  end
end
