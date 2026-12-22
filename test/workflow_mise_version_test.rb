# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# The mise each workflow and composite action installs with mise-action:
# one version, and one that reads mise.toml, which names the oldest that
# does. An older one stops a job at its setup, before it checks anything,
# as the one that verifies every file of lib/ each day did.
class WorkflowMiseVersionTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  # Each version mise-action is given, with the file that gives it.
  def versions
    Dir.glob(%w[.github/workflows/*.yml .github/actions/**/*.yml], base: ROOT).flat_map do |file|
      steps(YAML.safe_load_file(File.join(ROOT, file), aliases: true))
        .select { |step| step["uses"].to_s.start_with?("jdx/mise-action@") }
        .map { |step| [file, step.fetch("with").fetch("version").to_s] }
    end
  end

  # Every step of a workflow's jobs, or of a composite action.
  def steps(yaml)
    yaml.fetch("jobs", {}).values.flat_map { |job| job.fetch("steps", []) } + yaml.fetch("runs", {}).fetch("steps", [])
  end

  def test_every_job_installs_one_mise_that_reads_the_checkouts_configuration
    minimum = File.read(File.join(ROOT, "mise.toml"))[/^min_version = "([^"]+)"/, 1]
    found = versions

    assert_includes found.map(&:first), ".github/actions/misses-setup/action.yml"
    assert_equal 1, found.map(&:last).uniq.size, found.group_by(&:last).transform_values { |pairs| pairs.map(&:first).uniq }.inspect
    assert_operator Gem::Version.new(found.first.last), :>=, Gem::Version.new(minimum)
  end
end
