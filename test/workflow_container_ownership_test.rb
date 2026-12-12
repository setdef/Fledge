# frozen_string_literal: true

require_relative "test_helper"

# The glibc runtime's script runs a docker run that mounts the checkout,
# where Docker's root writes as the computer's root, and then ci.yml runs
# steps as the runner's account in that checkout. Whatever the container
# leaves root's, such as tmp, fails the next step that writes there (issue
# 329), so the container hands back what it wrote, as its last command.
class WorkflowContainerOwnershipTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  # The glibc runtime's container is started by this script, which hands
  # back what it wrote before the runner's next step runs.
  def test_the_glibc_runtime_script_hands_back_the_checkout_and_the_cache
    script = File.read(File.join(ROOT, ".github/scripts/glibc-runtime.sh"))

    assert_includes script, '.github/scripts/hand-back.sh /fledge "$XDG_CACHE_HOME/fledge"'
    assert_includes script, '-e FLEDGE_OWNER="$(id -u):$(id -g)"'
  end
end
