# frozen_string_literal: true

require "kdl"

# A reader of the part of KDL Schema 1.0.0 (kdl-org/kdl's SCHEMA-SPEC.md)
# that docs/reference/fledge-kdl.schema.kdl uses, and a judge of whether a
# KDL document conforms to it. No maintained KDL Schema validator exists for
# Ruby, and kdl-rb has none, so the tests carry this one. It refuses a
# schema node it does not read, so that no constraint goes unchecked.
#
# Readings the specification leaves open, which the schema's header states:
# a node definition with no value node takes no values, with no prop node no
# properties, and with no children node no children; a value node with no
# min or max takes any number; a value matches every pattern given; and a
# pattern is read as ECMAScript reads one without flags: it matches anywhere
# in the text, and ^ and $ are the text's start and end.
module KdlSchema
  # The schema the contract is about.
  PATH = File.expand_path("../../docs/reference/fledge-kdl.schema.kdl", __dir__)

  # A schema node this reader does not read, or a pattern outside the
  # dialect Ruby and ECMAScript read alike.
  class Unread < StandardError; end

  # A pattern, compiled for Ruby as ECMAScript reads it.
  module Pattern
    # Escapes that ECMAScript and Ruby read alike.
    SAME = %w[\\ / . - ^ $ * + ? ( ) [ ] { } | " t n v f r d x].freeze

    def self.compile(source)
      out = +""
      in_class = false
      chars = source.chars
      index = 0
      while index < chars.size
        char = chars[index]
        if char == "\\"
          following = chars[index + 1]
          raise Unread, "#{source}: the escape \\#{following} differs between Ruby and ECMAScript" unless SAME.include?(following)

          out << char << following
          index += 2
          next
        end
        out << translate(char, in_class, source, chars[index + 1, 2].join)
        in_class = true if char == "[" && !in_class
        in_class = false if char == "]" && in_class && chars[index - 1] != "["
        index += 1
      end
      Regexp.new(out)
    end

    def self.translate(char, in_class, source, following)
      return char if in_class
      raise Unread, "#{source}: . differs between Ruby and ECMAScript; write a class" if char == "."
      raise Unread, "#{source}: (?#{following[1]} is not read alike" if char == "(" && following.start_with?("?") && !":=!".include?(following[1].to_s)

      { "^" => "\\A", "$" => "\\z" }.fetch(char, char)
    end
  end

  # The checks on one value or property: its +types+ (nil for any), the
  # +choices+ of an enum, its +patterns+, its +longest+ length, and the
  # +tag+ patterns its type annotation must match.
  Check = Data.define(:types, :choices, :patterns, :longest, :tag) do
    # Why +value+, a KDL::Value, fails the check, or nil.
    def fault(value)
      raw = value.value
      return "has the type annotation (#{value.type})" if value.type && !tag&.all? { |pattern| value.type.match?(pattern) }
      return "is not a #{types.join(' or ')}" if types&.none? { |type| TYPES.fetch(type).call(raw) }
      return "is not one of #{choices.inspect}" if choices && !choices.include?(raw)
      return nil unless raw.is_a?(String)
      return "is longer than #{longest}" if longest && raw.length > longest

      "does not match #{patterns.find { |pattern| !raw.match?(pattern) }.inspect}" unless patterns.all? { |pattern| raw.match?(pattern) }
    end
  end

  # What each type of the schema takes.
  TYPES = {
    "string" => -> (raw) { raw.is_a?(String) },
    "number" => -> (raw) { raw.is_a?(Numeric) },
    "boolean" => -> (raw) { [true, false].include?(raw) },
  }.freeze

  # A node's values: how many, at least +min+ and at most +max+, and the
  # Check each passes.
  Values = Data.define(:min, :max, :check)

  # A property: its key, whether it is +required+, and its Check.
  Prop = Data.define(:key, :required, :check)

  # A node's definition: its +name+, how many of it a level holds, the
  # patterns of its +tag+ (nil for none given), its Values (nil for none),
  # its Props by key, and its children's definitions by name (nil for no
  # children).
  Definition = Data.define(:name, :min, :max, :tag, :values, :props, :children)

  # The schema: the definitions of the document's own nodes.
  class Schema
    def self.load(path = PATH)
      new(Reader.new.definitions(KDL.parse(File.read(path), version: 2, parse_types: false).nodes))
    end

    def initialize(definitions)
      @definitions = definitions
    end

    attr_reader :definitions

    # Every fault of +text+, a KDL 2 document, each with where it is; empty
    # when the document conforms.
    def faults(text)
      level(KDL.parse(text, version: 2, parse_types: false).nodes, @definitions, [], top: true)
    end

    private def level(nodes, definitions, trail, top: false)
      faults = nodes.flat_map { |node| node_faults(node, definitions[node.name], [*trail, node.name], top) }
      definitions.each_value do |definition|
        count = nodes.count { |node| node.name == definition.name }
        faults << "#{[*trail, definition.name].join(' > ')}: #{count} of it, not #{definition.min} to #{definition.max}" unless count.between?(definition.min, definition.max)
      end
      faults
    end

    private def node_faults(node, definition, trail, top)
      where = trail.join(" > ")
      return ["#{where}: no such node"] unless definition

      faults = []
      faults << "#{where}: has the type annotation (#{node.type})" if node.type && (definition.tag ? !definition.tag.all? { |pattern| node.type.match?(pattern) } : top)
      faults.concat(value_faults(node, definition.values, where))
      faults.concat(prop_faults(node, definition.props, where))
      return faults + ["#{where}: takes no children"] if definition.children.nil? && !node.children.empty?

      faults + level(node.children, definition.children || {}, trail)
    end

    private def value_faults(node, values, where)
      return node.arguments.empty? ? [] : ["#{where}: takes no values"] if values.nil?

      faults = node.arguments.filter_map { |value| (fault = values.check.fault(value)) && "#{where}: the value #{value.value.inspect} #{fault}" }
      count = node.arguments.size
      faults << "#{where}: #{count} values, not #{values.min} to #{values.max}" unless count.between?(values.min, values.max)
      faults
    end

    private def prop_faults(node, props, where)
      faults = node.properties.filter_map do |key, value|
        prop = props[key] or next "#{where}: no property #{key}="
        (fault = prop.check.fault(value)) && "#{where}: #{key}= #{fault}"
      end
      faults + props.values.select(&:required).reject { |prop| node.properties.key?(prop.key) }.map { |prop| "#{where}: needs #{prop.key}=" }
    end
  end

  # Reads the schema's KDL into definitions, refusing what it does not read.
  class Reader
    def definitions(nodes)
      document = nodes.fetch(0)
      raise Unread, "the schema's one node is document" unless nodes.size == 1 && document.name == "document"

      only(document, %w[info node])
      named(document.children.select { |child| child.name == "node" })
    end

    private def named(nodes) = nodes.to_h { |node| definition(node).then { |found| [found.name, found] } }

    private def definition(node)
      only(node, %w[min max tag value prop children], props: %w[description])
      children = child(node, "children")
      only(children, %w[node]) if children
      Definition.new(name: node.arguments.fetch(0).value, min: number(node, "min", 0), max: number(node, "max", Float::INFINITY),
        tag: tag(node), values: values(child(node, "value")), props: node.children.select { |each| each.name == "prop" }.to_h { |each| prop(each) },
        children: children && named(children.children))
    end

    private def values(node)
      return nil unless node

      only(node, %w[min max type enum pattern max-length tag], props: %w[description])
      Values.new(min: number(node, "min", 0), max: number(node, "max", Float::INFINITY), check: check(node))
    end

    private def prop(node)
      only(node, %w[required type enum pattern max-length tag], props: %w[description])
      key = node.arguments.fetch(0).value
      [key, Prop.new(key:, required: child(node, "required")&.arguments&.first&.value == true, check: check(node))]
    end

    private def check(node)
      Check.new(types: arguments(node, "type"), choices: arguments(node, "enum"), patterns: (arguments(node, "pattern") || []).map { |source| Pattern.compile(source) },
        longest: child(node, "max-length")&.arguments&.first&.value, tag: tag(node))
    end

    private def tag(node)
      found = child(node, "tag") or return nil
      only(found, %w[pattern])
      (arguments(found, "pattern") || []).map { |source| Pattern.compile(source) }
    end

    private def child(node, name) = node.children.find { |each| each.name == name }

    private def arguments(node, name) = child(node, name)&.arguments&.map(&:value)

    private def number(node, name, default) = child(node, name)&.arguments&.first&.value || default

    private def only(node, names, props: [])
      unread = node.children.map(&:name).find { |name| !names.include?(name) } || node.properties.keys.find { |key| !props.include?(key) }
      raise Unread, "#{node.name} #{node.arguments.map(&:value).join(' ')}: this reader does not read #{unread}" if unread
    end
  end
end
