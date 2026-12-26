# frozen_string_literal: true

require_relative "test_helper"

# Each link of a design document to a section, as GitHub follows it.
class DesignDocumentLinksTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def test_each_link_to_a_section_leads_to_one
    broken = Dir.glob("docs/contributors/design/*.md", base: ROOT).sort.flat_map do |page|
      prose(page).scan(/\]\(([^()\s:]*)#([^()\s]+)\)/).filter_map do |target, anchor|
        linked = target.empty? ? page : File.expand_path(target, File.join("/", File.dirname(page))).delete_prefix("/")
        "#{page} links to #{linked}##{anchor}" if linked.end_with?(".md") && !anchors(linked).include?(anchor)
      end
    end

    assert_empty broken
  end

  # The page at +path+ without its fenced code.
  private def prose(path) = File.read(File.join(ROOT, path), encoding: Encoding::UTF_8).gsub(/^```.*?^```$/m, "")

  # The anchors GitHub gives the headings of the page at +path+, a number
  # after each that repeats.
  private def anchors(path)
    seen = Hash.new(0)
    prose(path).scan(/^\#{1,6} +(.+?) *$/).map do |(heading)|
      slug = heading.gsub(/\[([^\]]*)\]\([^)]*\)/, "\\1").downcase.gsub(/[^\p{Word}\- ]/, "").tr(" ", "-")
      count = seen[slug]
      seen[slug] += 1
      count.zero? ? slug : "#{slug}-#{count}"
    end
  end
end
