# frozen_string_literal: true

# The fast check before a push (CONTRIBUTING.md, "Committing to the trunk"), which
# bin/check runs once the checkout is set up: each lint of the gate's
# that reads a file the commits about to be pushed change
# (tasks/fast_check.rb), over the files it changes where the lint can be
# narrowed so: RuboCop (on every file when its
# configuration or version changes), the shape of a Ruby file's header
# (tasks/ruby_header.rb), shellcheck, actionlint, and
# clang-format; that no released version's notes change
# (tasks/released_notes.rb), and that no merge conflict's markers are left
# (tasks/conflict_markers.rb); then usage lint when the Usage spec changes, REUSE, Alibi, Steep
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
# The check ends within CheckTime::LIMIT seconds of when bin/check started,
# however busy the computer is (tasks/check_time.rb). When the time runs
# out, it stops what still runs, names what it didn't finish, which CI runs
# after the push, and passes when nothing had failed. CI runs all of it,
# with the integration tests and RubyCritic, on every system.
desc "The fast check before a push, of the commits since BASE (default: the upstream, or origin/trunk, and with neither it stops and asks for one); bin/check sets up and runs it"
task :check, [:base] do |_task, arguments|
  require "timeout"
  require "yaml"
  require_relative "check_steps"
  require_relative "check_time"
  require_relative "chosen_tests"
  require_relative "conflict_markers"
  require_relative "fast_check"
  require_relative "released_notes"
  require_relative "ruby_header"
  require_relative "untracked_excludes"

  time = CheckTime.new
  # A test of the check that starts one of its own counts from its start.
  ENV.delete(CheckTime::STARTED)

  root = File.expand_path("..", __dir__)
  check = FastCheck.new(root:, base: arguments[:base])
  failures = []
  chosen = left_out = nil
  begin
    # A busy computer may take the whole time to read what changed.
    Timeout.timeout([time.left, 0.001].max) do
      puts "Checking #{check.commits.size} commit(s) since #{check.base[0, 12]}"

      # The gate's lint:fix rewrites a header the check leaves be, and the
      # step "Fail if the gate changed a file" then fails the run.
      failures.concat(RubyHeader.check(root, check.present))
      failures.concat(ConflictMarkers.check(root, since: check.base))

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
      puts "Running #{chosen.files.size} unit test file(s)"
      puts "Leaving #{chosen.slow.size} slow one(s) to CI: #{chosen.slow.join(' ')}" unless chosen.slow.empty?
    end
  rescue FastCheck::Error => e
    abort "❌ #{e.message}"
  rescue Timeout::Error
    puts "⏱ Time ran out before the check had read what changed: CI runs every lint and unit test after the push."
  else
    results, unfinished = UntrackedExcludes.environment(root, left_out) do |environment|
      steps = CheckSteps.new(check:, root:, tests: chosen.files, environment:)
      failures.concat(steps.problems)
      steps.run(ParallelRuns.new(grouped: false), time.left)
    end
    failures.concat(results.reject(&:passed).map { |result| result.job.name })
    unless unfinished.empty?
      puts "⏱ Time ran out. CI runs what didn't finish after the push:\n#{unfinished.map { |job| "  #{job.name}" }.join("\n")}"
      puts "Run a test file with: mise x -- bundle exec rake test TEST=test/a_test.rb"
    end
  end

  abort "❌ bin/check failed:\n#{failures.map { |failure| "  #{failure}" }.join("\n")}" unless failures.empty?
  puts "✅ bin/check passed"
end
