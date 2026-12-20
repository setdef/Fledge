# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# How CI's runs queue: a push to trunk never cancels a run in progress
# there.
class WorkflowConcurrencyTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  # With stable as the default branch, a push to trunk would cancel the
  # run before it in any workflow that reads the default branch (#405).
  def test_no_workflow_reads_the_repositorys_default_branch
    files = Dir[File.join(ROOT, ".github", "{workflows,actions}", "**", "*.yml")]

    refute_empty files
    files.each { |file| refute_includes File.read(file), "default_branch", file }
  end

  private def workflow(name)
    YAML.load_file(File.join(ROOT, ".github", "workflows", name), aliases: true)
  end
end
