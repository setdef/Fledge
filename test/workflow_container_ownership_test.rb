# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# A leg of ci.yml runs some steps in a docker run that mounts its checkout,
# where Docker's root writes as the computer's root, and then runs steps as
# the runner's account in that checkout. Whatever the container leaves
# root's, such as tmp, fails the next step that writes there (issue 329),
# so each such container hands back what it wrote, as its last command.
class WorkflowContainerOwnershipTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  WORKFLOW = YAML.safe_load_file(File.join(ROOT, ".github/workflows/ci.yml"), aliases: true)

  def container_steps
    WORKFLOW.dig("jobs", "check", "steps").select { |step| step["run"].to_s.include?(%(-v "$GITHUB_WORKSPACE:/fledge")) }
  end

  def test_the_leg_has_container_steps_that_share_its_checkout
    assert_operator container_steps.size, :>=, 3
  end

  def test_each_container_that_mounts_the_checkout_hands_it_back_when_it_ends
    container_steps.each do |step|
      run = step.fetch("run")

      assert_includes run, %(-e FLEDGE_OWNER="$(id -u):$(id -g)"), step["name"]
      assert_match(%r{trap '?"?\.github/scripts/hand-back\.sh /fledge[ /\w]*"?'? EXIT}, run, step["name"])
    end
  end

  # The glibc runtime's container is started by this script, which hands
  # back what it wrote before the runner's next step runs.
  def test_the_glibc_runtime_script_hands_back_the_checkout_and_the_cache
    script = File.read(File.join(ROOT, ".github/scripts/glibc-runtime.sh"))

    assert_includes script, '.github/scripts/hand-back.sh /fledge "$XDG_CACHE_HOME/fledge"'
    assert_includes script, '-e FLEDGE_OWNER="$(id -u):$(id -g)"'
  end
end
