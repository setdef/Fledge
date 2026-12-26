# frozen_string_literal: true

require "bundler/gem_tasks"

# The tasks' subprocesses build with Fledge and test it, and only Bundler
# puts Gemfile's gems from git on the load path, so each sets up the bundle,
# as under bundle exec. Rake itself has loaded default gems by now, so it
# can't set up the bundle in its own process.
ENV["BUNDLE_GEMFILE"] ||= File.expand_path("Gemfile", __dir__)
ENV["RUBYOPT"] = "-rbundler/setup #{ENV.fetch('RUBYOPT', nil)}".strip unless ENV["RUBYOPT"].to_s.include?("bundler/setup")

require "rdoc/task"
require_relative "tasks/lint_files"
RDoc::Task.new do |rdoc|
  rdoc.rdoc_dir = ENV["RDOC_OUTPUT"] || "tmp/rdoc"
  rdoc.main = "README.rdoc"
  # The files git tracks, so that the gems a build unpacks under an
  # example's vendor/cache are no part of Fledge's coverage.
  rdoc.rdoc_files.include(*LintFiles.documented(__dir__))
end

# Import all tasks from the tasks/ directory
Dir.glob("tasks/*.rake").each { |r| import r }

task default: %w[lint:fix test:all lint steep]
