# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/proving_branches"

# Which branches' runs a run of ci.yml goes by (tasks/proving_branches.rb).
class ProvingBranchesTest < Minitest::Test
  def test_a_release_branchs_run_goes_by_its_own_runs_and_then_trunks
    assert_equal %w[release/1.0 trunk], ProvingBranches.of("release/1.0")
  end

  # Whoever may push a branch could record a pass there, and a bisect/ branch
  # has commits that no other branch keeps.
  def test_any_other_run_goes_by_trunks_alone
    %w[trunk bisect/abc v1.0.0 721/merge fix/release/1.0].each { |name| assert_equal %w[trunk], ProvingBranches.of(name), name }
  end
end
