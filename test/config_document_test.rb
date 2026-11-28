# frozen_string_literal: true

require_relative "test_helper"

# How fledge.kdl is read as KDL 2: each node with the nodes that hold it,
# and a refusal of what is not KDL 2, with the line and column the kdl
# gem reports, and of what makes the gem raise a Ruby exception. A node
# has no line.
class ConfigDocumentTest < Minitest::Test
  def read(text)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "fledge.kdl")
      File.binwrite(path, text)
      Fledge::Config::Document.read(path)
    rescue Fledge::Error => e
      e.message.sub(path, "fledge.kdl")
    end
  end

  def shape(nodes)
    nodes.list.map { |node| [node.name, node.trail, node.values, node.properties, shape(node.children)] }
  end

  def test_reads_each_node_with_its_trail_values_properties_and_children
    nodes = read(%(name "Cool App"\n\n// a comment\nwindows {\n    msix name="Example.App" allow-unsigned=#false {\n        dependency "A.B" \\\n            min-version="1.0.0.0"\n    }\n}\nversion 1.5\n))

    assert_equal [
      ["name", [], ["Cool App"], {}, []],
      ["windows", [], [], {}, [["msix", ["windows"], [], { "name" => "Example.App", "allow-unsigned" => false }, [["dependency", ["windows", "msix"], ["A.B"], { "min-version" => "1.0.0.0" }, []]]]]],
      ["version", [], [1.5], {}, []],
    ], shape(nodes)
    assert_instance_of String, nodes.list.first&.name
    assert_instance_of String, nodes.list.first&.values&.first
  end

  def test_a_node_has_no_line
    refute_respond_to read(%(name "a"\n)).list.first, :line
  end

  # A node whose name comes more than once under one parent is held by its
  # first value in the trail of its children, as a message names it.
  def test_names_a_node_that_comes_more_than_once_by_its_first_value_in_its_childrens_trail
    nodes = read(%(file-association Text {\n    extensions txt\n}\nfile-association {\n    extensions md\n}\n))

    assert_equal [["file-association \"Text\""], ["a file-association node with no name"]], nodes.list.map { |node| node.children.list.first&.trail }
  end

  def test_says_where_a_node_is_by_the_nodes_that_hold_it_and_its_first_value_when_its_name_repeats
    where = -> (nodes) { nodes.list.first&.where&.sub(/\A.*fledge\.kdl/, "fledge.kdl") }

    assert_equal "fledge.kdl: name", where.call(read(%(name "a"\n)))
    assert_equal 'fledge.kdl: program "bin/cli"', where.call(read(%(program "bin/cli"\n)))
    assert_equal "fledge.kdl: a program node with no entry", where.call(read(%(program name=cli\n)))
    assert_equal 'fledge.kdl: file-association "Text"', where.call(read(%(file-association Text\n)))
    assert_equal "fledge.kdl: a file-association node with no name", where.call(read(%(file-association\n)))
    nodes = read(%(windows {\n    msix {\n        dependency "A.B"\n        dependency\n    }\n}\n))
    dependencies = nodes.list.first&.children&.list&.first&.children&.list&.map { |node| node.where.sub(/\A.*fledge\.kdl/, "fledge.kdl") }

    assert_equal ['fledge.kdl: windows: msix: dependency "A.B"', "fledge.kdl: windows: msix: a dependency node with no package"], dependencies
  end

  def test_reads_a_file_with_a_byte_order_mark
    assert_equal ["name"], read("\uFEFFname a\n").list.map(&:name)
  end

  def test_refuses_what_is_not_kdl_2_with_the_line_and_column_the_gem_reports
    assert_equal "fledge.kdl:2: this is not KDL 2: Unexpected NEWLINE in string literal at column 8", read(%(name a\nname "x\n))
    assert_equal %(fledge.kdl:3: this is not KDL 2: unexpected NEWLINE "\\n" at column 3), read(%(a {\n  b 1\n} \n))
    assert_match(/\Afledge\.kdl:1: this is not KDL 2: .* at column \d+; KDL 2 writes true, false, and null as #true, #false, and #null\z/, read("build-tools true\n"))
  end

  # The gem raises a TypeError of Ruby's, not its own ParseError, for a
  # string that a backslash ends the text in.
  def test_refuses_a_text_the_gem_raises_a_ruby_exception_for
    assert_equal "fledge.kdl: this is not KDL 2: the kdl gem could not read it (TypeError: no implicit conversion of nil into String)", read(%(name "x\\))
  end

  def test_refuses_a_file_that_is_not_utf_8_at_its_line
    assert_equal "fledge.kdl:2: fledge.kdl must be UTF-8 text, and this line is not", read("name a\nname \"\xff\"\n".b)
  end

  def test_refuses_a_type_annotation_by_the_node_that_has_it
    assert_equal "fledge.kdl: name has the type annotation (u8), which nothing in fledge.kdl takes; leave it out", read(%(name (u8)"x"\n))
    assert_equal "fledge.kdl: name has the type annotation (t), which nothing in fledge.kdl takes; leave it out", read(%((t)name "x"\n))
    assert_equal 'fledge.kdl: windows: msix: dependency "A.B" has the type annotation (u8), which nothing in fledge.kdl takes; leave it out',
      read(%(windows {\n    msix {\n        dependency "A.B" min-version=(u8)"1.0.0.0"\n    }\n}\n))
  end
end
