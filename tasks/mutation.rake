# frozen_string_literal: true

# Mutation testing of the files your commits change (tasks/mutation.rb).
# It stays out of bin/check, whose time it would multiply: each run is
# Stryker (for Ruby)'s dry run of the unit tests, then its run of the tests
# against each change.
mutation = lambda do |*options, base|
  require_relative "mutation"
  status = Mutation::CLI.new(root: File.expand_path("..", __dir__)).call(["--changed", *options, *(["--base", base] if base)])
  exit(status) unless status.zero?
end

desc "Try each change to the files of lib/ that the commits since BASE (default: the fast check's) and the working tree change, and those whose own unit tests change, and fail when a file has more changes that no test runs or that every test passes than test/mutation_record.yml lists, or fewer"
task :mutation, [:base] do |_task, arguments|
  mutation.call(arguments[:base])
end

namespace :mutation do
  desc "Write test/mutation_record.yml from the same run, for the files that are no worse than it lists"
  task :record, [:base] do |_task, arguments|
    mutation.call("--record", arguments[:base])
  end
end
