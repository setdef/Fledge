# frozen_string_literal: true

require "bundler"
require "open3"
require_relative "test_helper"

# The commands that comments and documents give with a plain ruby or rake,
# which start with no bundle. Each that builds with Fledge needs the gems
# Gemfile takes from git, which only Bundler puts on the load path.
class DocumentedCommandsTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  # Loaded before a command, it says as the command ends whether a gem from
  # git loads where the command's work runs: in a script itself, and in a
  # process that one of Rake's tasks starts.
  REPORT = 'require "ferro/usage_lib"; $stdout.puts "ferro loads"'

  # Each with arguments that end it before it builds or downloads anything.
  COMMANDS = {
    "tasks/cross_gems.rb" => [],
    "tasks/fledge_app.rb" => [],
    "tasks/mobile_parity.rb" => %w[no-such-command],
    "tasks/parallel_runs.rb" => [],
    "tasks/rbs_parity.rb" => [],
    "tasks/ruby_spec.rb" => %w[no-such-platform],
    "rake" => %w[--tasks],
  }.freeze

  COMMANDS.each do |command, arguments|
    define_method(:"test_#{File.basename(command, '.rb')}_runs_with_the_bundle") do
      rake = command == "rake"
      words = rake ? ["-S", command] : [command]
      report = rake ? "system(RbConfig.ruby, '-e', #{REPORT.inspect})" : REPORT
      output, = Bundler.with_unbundled_env do
        Dir.mktmpdir do |folder|
          probe = File.join(folder, "probe.rb")
          File.write(probe, "at_exit { #{report} }")
          Open3.capture2e(RbConfig.ruby, "-r", probe, *words, *arguments, chdir: ROOT)
        end
      end

      assert_includes output, "ferro loads"
    end
  end
end
