# frozen_string_literal: true

require_relative "test_helper"
require "fledge/code_resources"

# Fledge::CodeResources: links added to the list of a Mac bundle's sealed
# files, written as codesign writes them.
class CodeResourcesTest < Minitest::Test
  def entry(path, key, value)
    "\t\t<key>#{path}</key>\n\t\t<dict>\n\t\t\t<key>#{key}</key>\n\t\t\t<string>#{value}</string>\n\t\t</dict>\n"
  end

  def plist(*entries)
    "<plist version=\"1.0\">\n<dict>\n\t<key>files</key>\n\t<dict>\n\t</dict>\n\t<key>files2</key>\n\t<dict>\n" \
      "#{entries.join}\t</dict>\n\t<key>rules</key>\n\t<dict>\n\t\t<key>^Resources/</key>\n\t\t<true/>\n\t</dict>\n</dict>\n</plist>\n"
  end

  def test_each_link_is_listed_in_the_order_of_the_paths
    helper = entry("MacOS/tool", "requirement", "cdhash H\"12\"")
    data = entry("Resources/app/a&amp;b", "hash2", "x")
    last = entry("Resources/z", "hash2", "y")

    listed = Fledge::CodeResources.with_links(plist(helper, data, last),
      "Resources/app/é <1>" => "a&b <c> \"d\"", "Resources/app/a'b" => "a&b", "MacOS/app" => "../Resources/app")

    assert_equal plist(entry("MacOS/app", "symlink", "../Resources/app"), helper, data,
      entry("Resources/app/a'b", "symlink", "a&amp;b"), entry("Resources/app/é &lt;1&gt;", "symlink", "a&amp;b &lt;c&gt; \"d\""), last).b, listed
  end

  # Apple's rules leave these out of the list.
  def test_a_link_the_rules_leave_out_is_not_listed
    resources = plist(entry("Resources/a", "hash2", "x"))

    listed = Fledge::CodeResources.with_links(resources,
      "Resources/app/.DS_Store" => "a", "Resources/app/en.lproj/locversion.plist" => "a")

    assert_equal resources.b, listed
  end

  def test_a_list_it_cannot_read_is_refused
    error = assert_raises(Fledge::Error) { Fledge::CodeResources.with_links("<plist/>", "a" => "b") }

    assert_includes error.message, "no list of files"
  end
end
