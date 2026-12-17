# frozen_string_literal: true

# The check of what lib/'s tests miss (tasks/misses.rb), as CI runs it,
# over the commits since BASE and the working tree: pym runs the unit
# tests once over every file of lib/, and verifies in full each file the
# changes can have made worse, starting with the files they touch while
# that first run goes on. It writes test/misses.yml with what it
# measured of each file that got no worse, and fails for each file that
# did, naming the line of each miss the record lacks.
desc "Check what lib/'s tests miss in the files the commits since BASE (default: the upstream, or origin/trunk) can have made worse, and write test/misses.yml"
task :misses, [:base] do |_task, arguments|
  require_relative "fast_check"
  require_relative "misses"

  root = File.expand_path("..", __dir__)
  check = Misses::Check.new(root:, check: FastCheck.new(root:, base: arguments[:base]))
  begin
    files = check.chosen.lazy.map { |file| file.tap { puts "Verifying #{file} in full" } }
    judgment, = check.judge_each(files)
  rescue FastCheck::Error, Pym::Error => e
    abort "❌ #{e.message}"
  end
  puts "Wrote #{Misses::PATH}; commit it with the change" if check.write(judgment)
  regressions = judgment.regressions
  abort "❌ rake misses failed:\n#{regressions.join("\n")}" unless regressions.empty?
  puts "✅ rake misses passed"
end
