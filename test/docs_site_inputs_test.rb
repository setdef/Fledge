# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/step_inputs"

# CI builds the documentation site when a file of its check changes
# (StepInputs::SITE). A page can link to any file, and a link stops the
# build once its file is moved, so each file that a page links to has to be
# one of the check's.
class DocsSiteInputsTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  # The pages: the Markdown at the root and in docs/.
  PAGES = %w[*.md docs/**/*.md].freeze

  def test_every_file_a_page_links_to_is_one_of_the_sites_inputs
    inputs = StepInputs.new(root: ROOT).listing("site").map { |line| line.split(" ", 2).last }
    linked = pages.flat_map { |page| targets(page) }.uniq

    assert_includes linked, "LICENSE"
    assert_empty linked.reject { |target| inputs.any? { |input| input == target || input.start_with?("#{target}/") } }
  end

  private def pages
    PAGES.flat_map { |pattern| Dir.glob(pattern, base: ROOT) } - %w[AGENTS.md CLAUDE.md CLAUDE.local.md]
  end

  # The files of the repository that the page at +page+ links to, outside
  # its fenced code.
  private def targets(page)
    prose = File.read(File.join(ROOT, page), encoding: Encoding::UTF_8).gsub(/^ *```.*?^ *```$/m, "")
    prose.scan(/\]\((?![a-z]+:|#)([^()\s#]+)/).map do |(target)|
      File.expand_path(target.delete_prefix("/"), target.start_with?("/") ? ROOT : File.join(ROOT, File.dirname(page))).delete_prefix("#{ROOT}/")
    end.select { |target| File.exist?(File.join(ROOT, target)) }
  end
end
