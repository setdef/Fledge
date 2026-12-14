# frozen_string_literal: true

require_relative "test_helper"
require "rake"
require_relative "../tasks/mutation"

# rake mutation and rake mutation:record (tasks/mutation.rake) give the
# command line of tasks/mutation.rb the commits' changed files and the
# base that bin/check takes. Each test defines the tasks in a Rake
# application of its own, and stands in for the command line so that it
# runs no Stryker.
class MutationTaskTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  # The roots and command lines the task +name+ gives a command line
  # whose exit status is +status+, invoked with +arguments+.
  def given(name, arguments = [], status: 0)
    made = []
    command = Mutation::CLI
    command.define_singleton_method(:new) do |**kwargs|
      Object.new.tap do |cli|
        cli.define_singleton_method(:call) do |argv|
          made << [kwargs, argv]
          status
        end
      end
    end
    Rake.with_application(Rake::Application.new) do
      load File.join(ROOT, "tasks", "mutation.rake")
      Rake::Task[name].invoke(*arguments)
    end
    made
  ensure
    command.singleton_class.remove_method(:new)
  end

  def test_the_files_the_commits_change_are_covered
    assert_equal [[{ root: ROOT }, %w[--changed]]], given("mutation")
  end

  def test_the_base_given_is_passed_on
    assert_equal [[{ root: ROOT }, %w[--changed --base origin/trunk]]], given("mutation", %w[origin/trunk])
  end

  def test_the_record_task_records_the_same_files
    assert_equal [[{ root: ROOT }, %w[--changed --record --base abc]]], given("mutation:record", %w[abc])
  end

  def test_a_verdict_of_failure_ends_the_task_with_that_status
    error = assert_raises(SystemExit) { given("mutation", status: 1) }

    assert_equal 1, error.status
  end
end
