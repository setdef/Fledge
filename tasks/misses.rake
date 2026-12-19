# frozen_string_literal: true

# The check of what lib/'s tests miss (tasks/misses.rb), as CI runs it,
# over the commits since BASE and the working tree: pym runs the unit
# tests once over every file of lib/, and verifies in full each file the
# changes can have made worse, several at a time: first the files they
# touch and those a test file they change reaches, while that first run
# goes on, then the rest (Check#judge_together). It writes
# test/misses.yml with what it measured of each file that got no worse,
# and fails for each file that did, naming the line of each miss the
# record lacks. It leaves out every static change (Misses::Check,
# without_static); CI's step and the daily run hold the static changes
# after the push, and "misses[,static]" runs them here.
desc "Check what lib/'s tests miss in the files the commits since BASE (default: the upstream, or origin/trunk) can have made worse, and write test/misses.yml; pass static as the second argument to run static changes too"
task :misses, %i[base static] do |_task, arguments|
  require_relative "fast_check"
  require_relative "misses"

  root = File.expand_path("..", __dir__)
  check = Misses::Check.new(root:, check: FastCheck.new(root:, base: arguments[:base]), without_static: arguments[:static] != "static")
  begin
    sets = check.phases.lazy.map { |files| files.each { |file| puts "Verifying #{file} in full" } }
    judgment = check.judge_together(sets)
  rescue FastCheck::Error, Pym::Error => e
    abort "❌ #{e.message}"
  end
  puts "Wrote #{Misses::PATH}; commit it with the change" if check.write(judgment)
  regressions = judgment.regressions
  abort "❌ rake misses failed:\n#{regressions.join("\n")}" unless regressions.empty?
  puts "✅ rake misses passed"
end
