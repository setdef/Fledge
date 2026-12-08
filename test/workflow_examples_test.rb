# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/ci_plan"

# No workflow builds an example that locks a third party's gem, whose
# release or server could then turn a check red (issue 323). The
# examples stay as documentation, for developers to build with their
# real gems; CI's plan leaves such an example out of the apps whose
# files changed (CIPlan#apps), and this test reads the workflows for an
# example one of them names by its folder, outside a comment, as a step
# that builds it would.
class WorkflowExamplesTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def test_no_workflow_names_an_example_that_locks_a_third_partys_gem
    named = named_examples(workflow_text)
    assert_includes named, "hello"

    assert_empty named.select { |name| third_party?(name) }, "examples a workflow names that lock a third party's gem"
  end

  def test_an_example_is_named_by_its_folder_outside_a_comment
    text = <<~TEXT
      # examples/ghost is built here
      ruby fledge build examples/real
      apps: examples/hello test/fixtures/ghost
    TEXT
    assert_equal %w[hello real], named_examples(text)
  end

  # The folders under examples/ that +text+ names as examples/NAME, on
  # lines that are not comments.
  private def named_examples(text)
    lines = text.each_line.reject { |line| line.lstrip.start_with?("#") }.join
    lines.scan(%r{\bexamples/([\w-]+)}).flatten.uniq.sort
  end

  private def third_party?(name)
    lockfile = File.join(ROOT, "examples", name, "Gemfile.lock")
    File.file?(lockfile) && CIPlan.third_party?(File.read(lockfile))
  end

  private def workflow_text
    Dir[File.join(ROOT, ".github/workflows/*.yml")].map { |file| File.read(file) }.join("\n")
  end
end
