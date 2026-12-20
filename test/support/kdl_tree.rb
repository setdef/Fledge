# frozen_string_literal: true

require "ferro/kdl"

# A KDL 2 document as the checks of this repository's own KDL files read
# it: nodes with a name, a type annotation, arguments, properties, and
# children, whose values are plain Ruby values with their type
# annotations, by ferro-kdl, the gem Fledge reads fledge.kdl with.
module KdlTree
  Value = Data.define(:value, :type)
  Node = Data.define(:name, :type, :arguments, :properties, :children)

  # The nodes of +text+, a KDL 2 document.
  def self.parse(text) = Ferro::Kdl::KdlDocument.parse_v2(text).nodes.map { |node| read(node) }

  def self.read(node)
    entries = node.entries
    Node.new(name: node.name.value, type: node.ty&.value, arguments: entries.reject(&:name).map { |entry| value(entry) },
      properties: entries.filter_map { |entry| (key = entry.name) && [key.value, value(entry)] }.to_h,
      children: (node.children&.nodes || []).map { |child| read(child) })
  end

  def self.value(entry)
    raw = entry.value
    plain = if raw.is_string then raw.as_string elsif raw.is_integer then raw.as_integer elsif raw.is_float then raw.as_float elsif raw.is_bool then raw.as_bool end
    Value.new(value: plain, type: entry.ty&.value)
  end
end
