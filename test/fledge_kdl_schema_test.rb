# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/fledge_kdl_contract"

# docs/reference/fledge-kdl.schema.kdl, the schema of fledge.kdl, held to
# what fledge build takes and to docs/reference/fledge-kdl.md, so that the
# three describe one file.
class FledgeKdlSchemaTest < Minitest::Test
  # A kind of document the schema takes and fledge build refuses, by a
  # rule KDL Schema can't state: +reason+ says which, and +message+
  # matches fledge build's refusal.
  Known = Data.define(:reason, :message)

  # Every kind of document the schema and fledge build may differ on.
  KNOWN = [
    Known.new("an msix installer needs the publisher in the windows node's msix node, a rule between two nodes", /has msix, which needs the package's publisher/),
    Known.new("a windowed app or program needs an identifier, a rule between kind and identifier", /a windowed app needs an identifier/),
    Known.new("a file-association's folders=, defines-type=, and the lists in its braces depend on each other",
      /has folders=#true and files|has nothing to open|defines a type, so give it/),
    Known.new("no two programs share a name or an identifier, a rule between nodes", /are both (?:named|identified as)/),
    Known.new("an msix node lists each dependency once, a rule between nodes", /lists the dependency .* twice/),
    Known.new("a program's file must exist in the project, which is not a fact about the file", /but the project has no such file/),
    Known.new("a path of ship-ignored must exist in the project, which is not a fact about the file", /ship-ignored lists .* and the project has nothing there/m),
    Known.new("a license is an SPDX expression, whose parentheses a pattern can't count", /license must be an SPDX license expression/),
  ].freeze

  def schema = @schema ||= KdlSchema::Schema.load

  def seeds = @seeds ||= FledgeKdlContract.seeds

  def test_fledge_build_takes_what_the_schema_takes
    differences = []
    used = Set.new
    FledgeKdlContract::Judge.open do |judge|
      FledgeKdlContract::Cases.new(schema, seeds).all.each do |kase|
        faults = schema.faults(kase.text)
        message = judge.message(kase)
        next if faults.empty? == message.nil?

        known = KNOWN.find { |each| faults.empty? && each.message.match?(message) }
        used << known if known
        differences << "#{kase.label}: the schema says #{faults.first || 'yes'}; fledge build says #{message || 'yes'}" unless known
      end
    end
    assert_empty differences, differences.join("\n")
    assert_empty KNOWN - used.to_a, "a known difference that no case shows any more: drop it"
  end

  # Each part of the schema, a node, a property, or a choice of a value, by
  # its path from the document, and the same of the examples.
  def parts(definitions, trail = [])
    definitions.values.flat_map do |definition|
      path = [*trail, definition.name]
      props = definition.props.keys.map { |key| [*path, "#{key}="] }
      [path, *props, *parts(definition.children || {}, path)]
    end
  end

  def example_parts(nodes, trail = [])
    nodes.flat_map do |node|
      path = [*trail, node.name]
      [path, *node.props.keys.map { |key| [*path, "#{key}="] }, *example_parts(node.children, path)]
    end
  end

  def test_the_reference_shows_every_node_and_property_of_the_schema_in_an_example
    shown = example_parts(seeds.values.flatten)
    assert_empty parts(schema.definitions) - shown, "the schema has these, and no example in #{FledgeKdlContract::REFERENCE} shows them"
    assert_empty shown - parts(schema.definitions), "the reference's examples show these, and the schema has none"
  end

  # The names under +definition+, as the reference writes them: each node,
  # each property with its =, and each choice of a value, which a boolean
  # choice writes as KDL does.
  def names(definition)
    choices = [*definition.values&.check&.choices, *definition.props.values.flat_map { |prop| prop.check.choices.to_a }].map { |choice| (choice == true) ? "#true" : choice }
    own = [*definition.props.keys.map { |key| "#{key}=" }, *choices]
    own + (definition.children || {}).values.flat_map { |child| [child.name, *names(child)] }
  end

  # The reference's sections, by heading.
  def sections = File.read(FledgeKdlContract::REFERENCE).split(/^(?=## )/).to_h { |section| [section[/\A## (.+)$/, 1], section] }

  # The reference's text about each top-level node: its section, or its
  # row in a table of the Identity section.
  def texts
    rows = sections.fetch("Identity").lines.grep(/\A\| `[a-z-]+` \|/).to_h { |row| [row[/`([a-z-]+)`/, 1], row] }
    schema.definitions.keys.to_h { |name| [name, sections[name] || rows.fetch(name) { flunk "the reference has no section or Identity row for #{name}" }] }
  end

  def test_the_reference_names_every_part_the_schema_has_under_each_node
    missing = texts.flat_map do |name, text|
      names(schema.definitions.fetch(name)).uniq.reject { |part| text.include?("`#{part}`") || text.match?(/^#+ #{Regexp.escape(part)}$/) }.map { |part| "#{name}: #{part}" }
    end
    assert_empty missing, "the schema has these, and the reference's text about the node doesn't name them"
  end

  def test_the_reference_tables_list_only_parts_the_schema_has
    extra = sections.flat_map do |heading, text|
      definition = schema.definitions[heading]
      known = definition ? names(definition) : schema.definitions.keys
      listed = text.lines.filter_map { |line| line[/\A\| `([a-z0-9-]+=?)` \|/, 1] }
      (listed - known).map { |part| "#{heading}: #{part}" }
    end
    assert_empty extra, "the reference's tables list these, and the schema has no such part"
  end

  def test_the_schema_is_read_with_no_part_unread
    refusal = assert_raises(KdlSchema::Unread) { KdlSchema::Pattern.compile("a.b") }
    assert_match(/\. differs between Ruby and ECMAScript/, refusal.message)
    assert_raises(KdlSchema::Unread) { KdlSchema::Pattern.compile("\\sx") }
    assert_raises(KdlSchema::Unread) { KdlSchema::Pattern.compile("(?i)x") }
    assert_equal(/\Ax[.$^]\z/, KdlSchema::Pattern.compile("^x[.$^]$"))
    refute_empty schema.definitions
  end

  def test_the_schema_reads_a_missing_value_property_or_children_node_as_none
    faults = schema.faults(%(ios "x" y=1\nname "a" {\n    b\n}\nbuild-tools #true #false\n))
    assert_equal ["ios: takes no values", "ios: no property y=", "name: takes no children", "build-tools: 2 values, not 1 to 1"], faults
  end
end
