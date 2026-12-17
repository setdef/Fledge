# frozen_string_literal: true

# The line that the fast check before a push (tasks/check.rake) prints for
# the skips of one message in one integration test file: for a file it ran
# (tasks/skip_summary.rb), and for a file it reused, from what the file's
# pass recorded (tasks/integration_passes.rb).
SkipLine = Data.define(:file, :skipped, :tests, :message) do
  # The line, which says that only CI runs the tests.
  def to_s = "#{file}: #{skipped} of #{tests} tests skipped, so only CI runs them: #{message}"
end
