# frozen_string_literal: true

require_relative "test_helper"

# A step that runs apt in a container fetches from Ubuntu's and Debian's
# archives with .github/scripts/apt-update.sh, under its time limits, so
# that a host that stalls fails the step saying so inside the job's
# limit, and puts what it fetched where apt installs it from offline.
class WorkflowAptTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def test_apt_update_fetches_the_packages_it_is_given
    script = File.read(File.join(ROOT, ".github", "scripts", "apt-update.sh"))

    assert_includes script, "apt-get install --download-only"
    assert_match(/^Dir::Cache::Archives /, script, "the packages go where a docker-clean hook deletes them")
  end
end
