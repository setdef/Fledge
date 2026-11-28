# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require_relative "test_helper"
require "timeout"

# How fledge.kdl is read as KDL 2: each node with its line, and a refusal,
# with the line, of what is not KDL 2, including what the kdl gem itself
# gets wrong.
class ConfigDocumentTest < Minitest::Test
  def read(text)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "fledge.kdl")
      File.binwrite(path, text)
      # A parse that runs off the end of the text never returns.
      Timeout.timeout(5) { Fledge::Config::Document.read(path) }
    rescue Fledge::Error => e
      e.message.sub(path, "fledge.kdl")
    end
  end

  def shape(nodes)
    nodes.list.map { |node| [node.name, node.line, node.values, node.properties, shape(node.children)] }
  end

  def test_reads_each_node_with_its_line_values_properties_and_children
    nodes = read(%(name "Cool App"\n\n// a comment\nwindows {\n    msix name="Example.App" allow-unsigned=#false {\n        dependency "A.B" \\\n            min-version="1.0.0.0"\n    }\n}\nversion 1.5\n))

    assert_equal [
      ["name", 1, ["Cool App"], {}, []],
      ["windows", 4, [], {}, [["msix", 5, [], { "name" => "Example.App", "allow-unsigned" => false }, [["dependency", 6, ["A.B"], { "min-version" => "1.0.0.0" }, []]]]]],
      ["version", 10, [1.5], {}, []],
    ], shape(nodes)
    assert_instance_of String, nodes.list.first&.name
    assert_instance_of String, nodes.list.first&.values&.first
    assert_equal "fledge.kdl:1", read(%(name "a"\n)).list.first&.where&.sub(/\A.*fledge\.kdl/, "fledge.kdl")
  end

  # The kdl gem 2.2.0 refuses a space or a comment after a block's closing
  # brace, which KDL 2 allows.
  def test_reads_a_space_or_a_comment_after_a_closing_brace
    assert_equal [["macos", 1, [], {}, [["build", 2, ["1"], {}, []]]], ["name", 4, ["x"], {}, []]], shape(read(%(macos {\n    build "1"\n} \nname x\n)))
    assert_equal ["macos", "name"], read(%(macos {\n    build "1"\n} // the build\nname x\n)).list.map(&:name)
    assert_equal ["macos", "name"], read(%(macos { build "1"; } ; name x\n)).list.map(&:name)
  end

  def test_refuses_what_is_not_kdl_2_with_its_line
    assert_equal "fledge.kdl:2: this is not KDL 2: Unexpected NEWLINE in string literal at column 8", read(%(name a\nname "x\n))
    assert_equal "fledge.kdl:3: this is not KDL 2: Unterminated multi-line comment at column 10", read(%(name a\nname "x" /* oops\n))
    assert_equal "fledge.kdl:1: this is not KDL 2: the text ends inside a string", read(%(name "x\\))
    assert_match(/\Afledge\.kdl:1: this is not KDL 2: .* at column \d+; KDL 2 writes true, false, and null as #true, #false, and #null\z/, read("build-tools true\n"))
    assert_equal "fledge.kdl:2: fledge.kdl must be UTF-8 text, and this line is not", read("name a\nname \"\xff\"\n".b)
    assert_equal "fledge.kdl:1: name has the type annotation (u8), which nothing in fledge.kdl takes; leave it out", read(%(name (u8)"x"\n))
    assert_equal "fledge.kdl:1: name has the type annotation (t), which nothing in fledge.kdl takes; leave it out", read(%((t)name "x"\n))
  end
end
