# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require_relative "kdl_schema"

# What test/fledge_kdl_schema_test.rb compares: documents made from the
# examples in docs/reference/fledge-kdl.md and changed one part at a time,
# as the schema defines the parts, and for each whether the schema takes it
# (KdlSchema) and whether fledge build takes it (Fledge::App.at, which
# reads fledge.kdl, then checks the names and programs it gives).
module FledgeKdlContract
  ROOT = File.expand_path("../..", __dir__)

  # The reference the schema is held to.
  REFERENCE = File.join(ROOT, "docs/reference/fledge-kdl.md")

  # A node as a case writes it: values are Value, properties a Hash of
  # them by key.
  Node = Data.define(:name, :type, :values, :props, :children)

  # A value and its type annotation, or nil.
  Value = Data.define(:value, :type)

  # Writes nodes as KDL 2, every string quoted, and every character KDL
  # could read otherwise than as itself escaped.
  module Text
    ESCAPED = /["\\\x00-\x1f\x7f\u0080-\u00a0\u1680\u2000-\u200f\u2028-\u202f\u205f\u2066-\u2069\u3000\ufeff]/

    def self.document(nodes) = "#{nodes.map { |node| node(node, '') }.join("\n")}\n"

    def self.node(node, indent)
      line = "#{indent}#{annotation(node.type)}#{string(node.name)}"
      line += node.values.map { |value| " #{value(value)}" }.join
      line += node.props.map { |key, value| " #{string(key)}=#{value(value)}" }.join
      return line if node.children.empty?

      "#{line} {\n#{node.children.map { |child| node(child, "#{indent}    ") }.join("\n")}\n#{indent}}"
    end

    def self.value(value) = annotation(value.type) + scalar(value.value)

    def self.annotation(type) = type ? "(#{string(type)})" : ""

    def self.scalar(raw)
      case raw
      when String then string(raw)
      when true then "#true"
      when false then "#false"
      when nil then "#null"
      else raw.to_s
      end
    end

    def self.string(text) = "\"#{text.gsub(ESCAPED) { |char| %w[" \\].include?(char) ? "\\#{char}" : "\\u{#{char.ord.to_s(16)}}" }}\""
  end

  # The examples of each node the reference's kdl blocks give, by the
  # node's name, read as Node.
  def self.seeds(reference = REFERENCE)
    lines = File.readlines(reference)
    blocks = lines.each_index.filter_map do |index|
      next unless lines[index].start_with?("```kdl")

      lines[(index + 1)..].take_while { |line| line.strip != "```" }.join
    end
    blocks.flat_map { |text| KDL.parse(text, version: 2, parse_types: false).nodes.map { |node| read(node) } }.uniq.group_by(&:name)
  end

  def self.read(node)
    Node.new(name: node.name, type: node.type, values: node.arguments.map { |value| Value.new(value: value.value, type: value.type) },
      props: node.properties.transform_values { |value| Value.new(value: value.value, type: value.type) }, children: node.children.map { |child| read(child) })
  end

  # One document to judge: +label+ says how it was made.
  Case = Data.define(:label, :nodes) do
    def text = Text.document(nodes)
  end

  # The documents: each example of each node, beside the nodes that let a
  # windowed app's nodes stand; and, once for each part the schema defines,
  # on the first example that has it, that example changed in that part: a
  # node dropped, given twice, renamed, annotated, or given a property or a
  # child no node takes; a value or a property dropped, added, or replaced
  # by each of #tries.
  class Cases
    # The nodes beside each example but a program's, which stands alone.
    CONTEXT = [
      Node.new(name: "kind", type: nil, values: [Value.new(value: "windowed", type: nil)], props: {}, children: []),
      Node.new(name: "identifier", type: nil, values: [Value.new(value: "com.example.CoolApp", type: nil)], props: {}, children: []),
    ].freeze

    # Strings that each value and property is tried with where the schema
    # takes them: the edges of the rules fledge.kdl's values follow.
    PROBES = [
      "x",
      " x",
      "x.",
      "x\\y",
      "x:y",
      "x?y",
      "x\ry",
      "\u00a0x",
      "\u3000",
      "a b c",
      "con",
      "CON.txt",
      "com1",
      "LPT9.log",
      "console.app",
      "nul.",
      "aux2",
      "a/b",
      "/a",
      "a/",
      "a//b",
      "./a",
      "../a",
      "a/./b",
      "a/../b",
      ".a",
      "a..",
      "...",
      "icons/app",
      "icons/app.png",
      "app.ICNS",
      "app.ico.x",
      "app\n.png",
      "1",
      "1.2",
      "1.2.3",
      "2.0.0-beta.1",
      "1.10",
      "1.2 ",
      "1.2\n",
      " 1.2",
      "v1",
      "1..2",
      "1.2-",
      "1.2.a",
      "1-b.c",
      "com.example.CoolApp",
      "com.example",
      "a.b",
      "a",
      "-a.b",
      "a_b.c",
      "a.b-",
      "#{'a' * 63}.#{'b' * 64}",
      "#{'a' * 64}.#{'b' * 64}",
      "https://example.com/cool-app",
      "http://x",
      "https://",
      "ftp://x",
      "https://x y",
      "https://x\"y",
      "HTTPS://x",
      "libgtk-3.so.0",
      "libfoo.so",
      "libfoo.so.1.2",
      "libfoo.so.x",
      "lib/foo.so",
      "libSDL3.so",
      "SDL3.so",
      "libSDL3.0.dylib",
      "foo.dylib.1",
      "Gtk-4.0",
      "Gtk-4",
      "_G1-0.1",
      "1Gtk-4.0",
      "libgtk-4-1",
      "libadwaita-1-0 (>= 1.4)",
      "libfoo1t64 | libfoo1",
      "libfoo1t64|libfoo1",
      "libgtk-4.so.1",
      "libfoo:any",
      "Libfoo",
      "libfoo (>> 1)",
      "libfoo (~ 1)",
      "libfoo, libbar",
      "libgtk-4.so.1x",
      "417",
      "1.2.417",
      "1.2.3.4",
      "1.",
      "LOCAL",
      "Example.CoolApp",
      "ab",
      "abc",
      "a" * 50,
      "a" * 51,
      "CN=Example",
      "CN=",
      "CN= x",
      "cn=x",
      "1N=x",
      "CN.O=x",
      "CN=Microsoft Corporation, O=Microsoft Corporation",
      "2.7.0.0",
      "0.0.0.0",
      "65535.65535.65535.65535",
      "65536.0.0.0",
      "01.0.0.0",
      "1.2.3.4.5",
      "zip",
      ".zip",
      "tar.gz",
      "c++",
      "application/zip",
      "text/",
      "a/b/c",
      "public.plain-text",
      "public",
      "public..x",
      "dmg",
      "msix",
      "exe",
      "Editor",
    ].uniq.freeze

    # What each value and property is tried with wherever it is: empty and
    # blank strings, white space and control characters, and a value of
    # each type but a string.
    EDGES = ["", " ", "\t", "\u0000", "a\u0000b", "\u00a0", "x\ny", true, false, 1, 1.5, nil].freeze

    # What the example's own value is bent with, at its front and its end.
    BENDS = [" ", "\n", "\u0000", "\u00a0", ".", "/", "\\", "-", ":", "A"].freeze

    def initialize(schema, seeds)
      @schema = schema
      @seeds = seeds
      @done = Set.new
    end

    def all
      @seeds.flat_map do |name, examples|
        beside = (name == "program") ? [] : CONTEXT.reject { |node| node.name == name }
        examples.each_with_index.flat_map do |example, index|
          label = "#{name} ##{index + 1}"
          [[label, [example]], *changes(example, @schema.definitions.fetch(name), [], label, [name])].map do |how, changed|
            Case.new(label: how, nodes: [*beside, *changed])
          end
        end
      end
    end

    # Each change of the node at +path+ in +root+ and its children, once for
    # each part the schema defines (+where+), as [label, the top-level nodes
    # it gives].
    private def changes(root, definition, path, label, where)
      node = path.reduce(root) { |at, index| at.children.fetch(index) }
      edit = -> (how, &block) { ["#{label}: #{how}", replace(root, path, &block)] }
      found = (@done.add?(where) ? structure(edit, path.empty?) + values(node, definition, edit) : []) + props(node, definition, edit, where)
      found + node.children.each_with_index.flat_map do |child, index|
        changes(root, definition.children&.fetch(child.name, nil) || definition, [*path, index], "#{label} > #{child.name}", [*where, child.name])
      end
    end

    private def structure(edit, root)
      nope = Node.new(name: "nope", type: nil, values: [], props: {}, children: [])
      [
        *([edit.call("dropped") { [] }] unless root),
        edit.call("twice") { |own| [own, own] },
        edit.call("renamed") { |own| [own.with(name: "nope")] },
        edit.call("annotated") { |own| [own.with(type: "t")] },
        edit.call("with a property no node takes") { |own| [own.with(props: own.props.merge("nope" => Value.new(value: 1, type: nil)))] },
        edit.call("with a child no node takes") { |own| [own.with(children: [*own.children, nope])] },
        edit.call("with no values") { |own| [own.with(values: [])] },
        edit.call("with a value more") { |own| [own.with(values: [*own.values, own.values.first || Value.new(value: "x", type: nil)])] },
      ]
    end

    private def values(node, definition, edit)
      first = node.values.first or return []

      set = -> (own, value) { own.with(values: [value, *own.values.drop(1)]) }
      tries(definition.values&.check, first.value).map do |raw|
        edit.call("its value as #{raw.inspect}") { |own| [set.call(own, Value.new(value: raw, type: nil))] }
      end + [edit.call("its value annotated") { |own| [set.call(own, first.with(type: "t"))] }]
    end

    private def props(node, definition, edit, where)
      definition.props.values.flat_map do |prop|
        key = prop.key
        next [] unless @done.add?([*where, "#{key}="])

        given = node.props.fetch(key, Value.new(value: "x", type: nil))
        tries(prop.check, given.value).map do |raw|
          edit.call("#{key}= as #{raw.inspect}") { |own| [own.with(props: own.props.merge(key => Value.new(value: raw, type: nil)))] }
        end + [
          edit.call("without #{key}=") { |own| [own.with(props: own.props.except(key))] },
          edit.call("#{key}= annotated") { |own| [own.with(props: own.props.merge(key => given.with(type: "t")))] },
        ]
      end
    end

    # What a value or property the schema checks with +check+, given as
    # +given+, is tried with: each of PROBES the schema takes there, the
    # schema's choices for it, EDGES, and +given+ bent at either end by each
    # of BENDS, cut short at either end, and in capitals.
    private def tries(check, given)
      taken = PROBES.select { |probe| check.nil? || check.fault(KDL::Value.new(probe)).nil? }
      bent = given.is_a?(String) ? [*BENDS.flat_map { |bend| ["#{bend}#{given}", "#{given}#{bend}"] }, given[1..], given[0...-1], given.upcase] : []
      [*taken, *check&.choices, *EDGES, *bent].uniq
    end

    # The top-level nodes once the node at +path+ under +root+ is replaced
    # by what the block gives for it.
    private def replace(root, path, &block)
      return block.call(root) if path.empty?

      index, *rest = path
      [root.with(children: root.children.each_with_index.flat_map { |child, at| (at == index) ? replace(child, rest, &block) : [child] })]
    end
  end

  # Whether fledge build takes a document, asked of Fledge::App.at in a
  # project of its own that holds main.rb, and the file of each program and
  # each ship-ignored path the document names that every system's folders
  # can hold.
  class Judge
    # A program's file the judge makes: names of letters, digits, and
    # <tt>_ - . </tt> and spaces, none of which ends in a period or a space.
    ENTRY = %r{\A(?:[A-Za-z0-9_-](?:[A-Za-z0-9_. -]*[A-Za-z0-9_-])?/)*[A-Za-z0-9_-](?:[A-Za-z0-9_. -]*[A-Za-z0-9_-])?\z}

    # A name Windows keeps for a device, which the judge makes no file of,
    # so that a case gives the same answer on every system.
    DEVICE = /\A(?:con|prn|aux|nul|com\d|lpt\d)(?:\.|\z)/i

    def self.open
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, "main.rb"), "")
        yield new(dir)
      end
    end

    def initialize(dir)
      @dir = dir
    end

    # nil when fledge build takes the Case +kase+ as the project's
    # fledge.kdl, or else Fledge's message.
    def message(kase)
      File.write(File.join(@dir, "fledge.kdl"), kase.text)
      kase.nodes.each do |node|
        entry(node.values.first&.value) if node.name == "program"
        node.values.each { |value| entry(value.value) } if node.name == "ship-ignored"
      end
      Fledge::App.at(@dir, home: File.join(@dir, "home"))
      nil
    rescue Fledge::Error => e
      e.message
    end

    # Makes the program's file +entry+ when it is of ENTRY's form and no
    # file an earlier case made is in its way.
    private def entry(entry)
      return unless entry.is_a?(String) && entry.match?(ENTRY) && entry.split("/").none? { |part| part.match?(DEVICE) }

      path = File.join(@dir, entry)
      FileUtils.mkdir_p(File.dirname(path))
      FileUtils.touch(path) unless File.directory?(path)
    rescue Errno::EEXIST, Errno::ENOTDIR
      nil
    end
  end
end
