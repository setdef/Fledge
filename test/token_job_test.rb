# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/token_job"

# The check that a job holding the release App's token runs nothing from
# the checkout (test/support/token_job.rb) has to find what it is meant to
# find, and to leave git's own commands alone.
class TokenJobTest < Minitest::Test
  include TokenJob

  def test_the_check_finds_code_from_the_checkout
    ["ruby tasks/setup.rb", "bundle exec rake", "mise x -- git push", ".github/scripts/pin-push.sh", "bash x.sh", ". ./env"].each do |script|
      assert_match FROM_THE_CHECKOUT, script
    end
  end

  def test_the_check_leaves_git_alone
    refute_match FROM_THE_CHECKOUT, %(git bundle verify --quiet "$MOVES/moves.bundle"\ngit push "$remote" "$moves:refs/heads/trunk")
  end
end
