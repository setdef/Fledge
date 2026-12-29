# frozen_string_literal: true

# The branches whose runs of ci.yml a run goes by: the ones it takes the
# newest green run from (PlanBase), and whose passes of a check it reuses
# (PassedSteps).
module ProvingBranches
  # Fledge's trunk, whose runs every run goes by.
  TRUNK = "trunk"

  # The branches that a run for +branch+ goes by, the one whose commits come
  # last in its history first.
  def self.of(_branch) = [TRUNK]
end
