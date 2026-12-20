# frozen_string_literal: true

# The fast check before a push (CONTRIBUTING.md, "Committing to the trunk"), which
# bin/check runs once the checkout is set up: each lint of the gate's
# that reads a file the commits about to be pushed change
# (tasks/fast_check.rb), over the files it changes where the lint can be
# narrowed so: RuboCop (on every file when its
# configuration or version changes), the shape of a Ruby file's header
# (tasks/ruby_header.rb), shellcheck, actionlint, and
# clang-format; then usage lint when the Usage spec changes, REUSE, Alibi, Steep
# and the RBS checks when typed code changes, RDoc's coverage when
# documented code changes, the unit tests, and the package check
# (tasks/package.rake), which loads Fledge as an installed gem with only
# its gemspec's gems, as nothing else here does. Where this Ruby can
# fork, only the unit test files whose last pass here no longer holds
# run, each in a process of its own (tasks/unit_check.rb).
# The unit tests run in one lane and every other step one after another
# in a second, at the same time (tasks/check_steps.rb), so the check
# takes about as long as the longer lane. Each step prints its output
# whole when it ends, never among another's. Every step runs, whichever
# fail, and the check names the failed steps last. Stopping the check
# stops everything it started (tasks/process_tree.rb).
# The integration tests, RubyCritic, which fails nothing, and the unit
# tests whose pass the check reuses are the gate's (rake), on every
# system, which CI runs after the push.
desc "The fast check before a push, of the commits since BASE (default: the upstream, or origin/trunk, and with neither it stops and asks for one); bin/check sets up and runs it"
task :check, [:base] do |_task, arguments|
  require "fileutils"
  require "tmpdir"
  require_relative "check_steps"
  require_relative "fast_check"
  require_relative "test_passes"
  require_relative "ruby_header"
  require_relative "unit_check"

  root = File.expand_path("..", __dir__)
  check = FastCheck.new(root:, base: arguments[:base])
  begin
    puts "Checking #{check.commits.size} commit(s) since #{check.base[0, 12]}"
  rescue FastCheck::Error => e
    abort "❌ #{e.message}"
  end

  # The gate's lint:fix rewrites a header the check leaves be, and the
  # step "Fail if the gate changed a file" then fails the run.
  failures = RubyHeader.check(root, check.present)

  unit_passes = UnitCheck.passes(root) if UnitCheck.possible?(root)
  before = unit_passes&.files
  FileUtils.mkdir_p(File.join(root, "tmp"))
  Dir.mktmpdir("used-code-", File.join(root, "tmp")) do |used_code|
    unit = unit_passes && UnitCheck.new(root:, passes: unit_passes, used_code:)
    puts "Reusing the passes of #{unit.reused.size} unit test file(s), whose inputs are as they were when each passed here" unless unit.nil? || unit.reused.empty?
    steps = CheckSteps.new(check:, root:, unit:)
    failures.concat(steps.problems)
    results = steps.run(ParallelRuns.new(grouped: false))
    failures.concat(results.reject(&:passed).map { |result| result.job.name })
    puts "Leaving every pass unrecorded, because a file changed while the tests ran" unless unit_passes.nil? || unit_passes.record(used_code, before:)
  end

  abort "❌ bin/check failed:\n#{failures.map { |failure| "  #{failure}" }.join("\n")}" unless failures.empty?
  puts "✅ bin/check passed"
end
