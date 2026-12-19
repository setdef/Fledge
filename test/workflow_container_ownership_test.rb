# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# The glibc runtime's script runs a docker run that mounts the checkout,
# where Docker's root writes as the computer's root, and then ci.yml runs
# steps as the runner's account in that checkout. Whatever the container
# leaves root's, such as tmp, fails the next step that writes there (issue
# 329), so the container hands back what it wrote, as its last command.
class WorkflowContainerOwnershipTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  # The glibc runtime's container is started by this script, which hands
  # back what it wrote before the runner's next step runs.
  def test_the_linux_runtime_script_hands_back_the_checkout_and_the_cache
    script = File.read(File.join(ROOT, ".github/scripts/linux-runtime.sh"))

    assert_includes script, '.github/scripts/hand-back.sh /fledge "$XDG_CACHE_HOME/fledge"'
    assert_includes script, '-e FLEDGE_OWNER="$(id -u):$(id -g)"'
  end

  # The musl runtimes' checks run in Alpine through one script, so that
  # the container's command is written once, for this step and for
  # rake runtime:prove, and a step of ci.yml holds no docker run of it.
  def test_the_alpine_step_runs_the_script_that_starts_the_container
    steps = YAML.load_file(File.join(ROOT, ".github/workflows/ci.yml"), aliases: true).dig("jobs", "check", "steps")
    step = steps.find { |each| each["name"].to_s.start_with?("Run the tests, check parity, and run ruby/spec in Alpine") }

    assert_equal '.github/scripts/run-alpine-checks.sh "$MUSL" "$RUNNER_TEMP/runtimes/$MUSL"', step.fetch("run")
    refute(steps.any? { |each| each["run"].to_s.include?("docker run") && each["run"].to_s.include?("alpine-checks.sh") })
  end
end
