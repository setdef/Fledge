# frozen_string_literal: true

# The fast check before a push (CONTRIBUTING.md, "Committing to the trunk"), which
# bin/check runs once the checkout is set up: each lint of the gate's
# that reads a file the commits about to be pushed change
# (tasks/fast_check.rb), over the files it changes where the lint can be
# narrowed so: RuboCop (on every file when its
# configuration or version changes), the shape of a Ruby file's header
# (tasks/ruby_header.rb), shellcheck, actionlint, and
# clang-format; that no released version's notes change
# (tasks/released_notes.rb); then usage lint when the Usage spec changes, REUSE, Alibi, Steep
# and the RBS checks when typed code changes (over the changed files of
# lib/ alone where no signature does), RDoc's coverage when
# documented code changes; and the unit test files the change calls for
# (tasks/chosen_tests.rb), but the slow ones. They all run at once, each in
# a process of its own, the lints first (tasks/check_steps.rb). Each step
# prints its output whole when it ends, never among another's, and a test
# file only when it fails. Every step runs, whichever fail, and the check
# names the failed steps last. Stopping the check stops everything it started
# (tasks/process_tree.rb).
#
# The lints and tests share one time limit (CHECK_SECONDS). It is a safety
# net: what the check chooses is meant to end within it. When it ends, the
# check stops what still runs, names what it didn't finish, and passes when
# nothing had failed. CI runs all of it after the push, with the integration
# tests and RubyCritic, on every system.
desc "The fast check before a push, of the commits since BASE (default: the upstream, or origin/trunk, and with neither it stops and asks for one); bin/check sets up and runs it"
task :check, [:base] do |_task, arguments|
  require "yaml"
  require_relative "check_steps"
  require_relative "chosen_tests"
  require_relative "fast_check"
  require_relative "released_notes"
  require_relative "ruby_header"
  require_relative "untracked_excludes"

  # The hook's 60 seconds, less what setup takes before the check starts.
  check_seconds = 40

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

  changelog = File.join(root, ReleasedNotes::CHANGELOG)
  if check.changed.include?(ReleasedNotes::CHANGELOG)
    after = File.exist?(changelog) ? File.read(changelog, encoding: Encoding::UTF_8) : ""
    failures.concat(ReleasedNotes.check(check.at_base(ReleasedNotes::CHANGELOG).to_s, after) do |version|
      check.as_first_written(ReleasedNotes::CHANGELOG, "## [#{version}]")
    end)
  end

  left_out = check.untracked
  puts "Leaving out what git neither tracks nor ignores (git add it to check it):\n#{left_out.map { |path| "  #{path}" }.join("\n")}" unless left_out.empty?

  durations = YAML.safe_load_file(File.join(root, ParallelRuns::DURATIONS))
  chosen = ChosenTests.new(root:, changed: check.changed, durations:, untracked: left_out)
  tests = chosen.files
  puts "Running #{tests.size} unit test file(s)"
  puts "Leaving #{chosen.slow.size} slow one(s) to CI: #{chosen.slow.join(' ')}" unless chosen.slow.empty?
  results, unfinished = UntrackedExcludes.environment(root, left_out) do |environment|
    steps = CheckSteps.new(check:, root:, tests:, environment:)
    failures.concat(steps.problems)
    steps.run(ParallelRuns.new(grouped: false), check_seconds)
  end
  failures.concat(results.reject(&:passed).map { |result| result.job.name })
  unless unfinished.empty?
    puts "⏱ Not finished within #{check_seconds} s, which CI runs after the push:\n#{unfinished.map { |job| "  #{job.name}" }.join("\n")}"
    puts "The check is meant to end within its limit: report this as a fault, to be fixed by a faster test, or by moving one that starts processes to test/integration."
    puts "Run a test file with: mise x -- bundle exec rake test TEST=test/a_test.rb"
  end

  abort "❌ bin/check failed:\n#{failures.map { |failure| "  #{failure}" }.join("\n")}" unless failures.empty?
  puts "✅ bin/check passed"
end
