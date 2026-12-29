# frozen_string_literal: true

# The branches whose runs of ci.yml a run goes by: the ones it takes the
# newest green run from (PlanBase), and whose passes of a check it reuses
# (PassedSteps).
module ProvingBranches
  # The branch whose runs every run goes by.
  TRUNK = "trunk"

  # What the names start with of the branches on which an older version gets
  # its fixes, such as release/1.0.
  RELEASE = "release/"

  # The branches that a run for the branch or tag +name+ goes by, the one
  # whose commits come last in its history first. A release branch goes by
  # its own runs too, since each fix is on the ones before it, and no other
  # branch goes by them.
  def self.of(name) = name.start_with?(RELEASE) ? [name, TRUNK] : [TRUNK]
end
