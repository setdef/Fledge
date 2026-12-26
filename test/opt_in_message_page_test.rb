# frozen_string_literal: true

require_relative "test_helper"

# What fledge.kdl's page says a build prints for opt-in-components. The
# runtimes a release publishes each hold a component that only an opt-in
# runtime may, which licensing.md lists, so only a ruby that a project
# chooses with the ruby node leads to the message for a runtime with none.
class OptInMessagePageTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def test_the_message_for_a_runtime_with_no_such_component_says_when_a_build_prints_it
    page = File.read(File.join(ROOT, "docs/reference/fledge-kdl.md"), encoding: Encoding::UTF_8)

    refute_empty platforms
    assert_empty platforms - platforms_with_opt_in_only_components, "these opt-in runtimes would print the message"
    messages = page.lines.grep(/which holds no component under a license/)

    assert_empty messages.grep_v(/\[`ruby`\]\(#ruby\)/)
  end

  private def licensing = File.read(File.join(ROOT, "docs/reference/licensing.md"), encoding: Encoding::UTF_8)

  # Each platform with a section of its own, by the names in its heading.
  private def platforms = licensing.scan(/^## (?:macOS|Linux|Windows|iOS|Android)[^(\n]*\((.+)\)$/).flatten

  private def platforms_with_opt_in_only_components
    table = licensing[/^## Components that only an opt-in runtime contains$.*?(?=^## )/m].to_s
    table.scan(/^\| [^|(]+\(([^)]+)\) \|/).flatten.uniq
  end
end
