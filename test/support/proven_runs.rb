# frozen_string_literal: true

# What ci.yml adds to a job that only checks the commit, so that a proven
# run (a version commit whose parent's run passed) does none of its work
# (test/workflow_proven_test.rb), which the tests of a job's steps and
# runner read through.
module ProvenRuns
  # The condition every step of such a job has beside its own.
  GUARD = "needs.changes.outputs.proven != 'true'"

  # The runner a proven run takes in place of a job's own.
  LINUX = "ubuntu-24.04"

  # What a step's +condition+ says apart from the guard: "" for the guard
  # alone.
  def self.own(condition)
    condition = condition.to_s
    return "" if condition == GUARD

    condition[/\A#{Regexp.escape(GUARD)} && \((.*)\)\z/m, 1] || condition
  end

  # The runner a job's +label+ names where a run is not proven: the label
  # as it was before the substitute, whether it names a matrix's runner or
  # one.
  def self.runner(label)
    label.to_s[/\A\$\{\{ needs\.changes\.outputs\.proven == 'true' && '#{Regexp.escape(LINUX)}' \|\| (?:'(.+)'|(matrix\.os)) \}\}\z/, 1] ||
      (label.to_s.include?("|| matrix.os }}") ? "${{ matrix.os }}" : label)
  end
end
