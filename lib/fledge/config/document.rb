# frozen_string_literal: true

require_relative "../error"
require_relative "node"
require_relative "nodes"

module Fledge
  class Config
    # A project's <tt>fledge.kdl</tt>, read as a {KDL 2}[https://kdl.dev]
    # document into Config::Node values.
    #
    # The +ferro-kdl+ gem parses the text (<tt>KdlDocument.parse_v2</tt>),
    # and a message about a node names it by its path (Config::Node), since
    # a node carries no line. A text the gem refuses is refused at the
    # line and column where the gem's first diagnostic points, which this
    # class counts from the diagnostic's byte span. The gem loads with the
    # first file this class reads, so a build of a project with no
    # <tt>fledge.kdl</tt> loads none of it.
    #
    # It refuses a type annotation, such as <tt>(u8)5</tt>, which nothing
    # in the file takes, and a file that is not UTF-8.
    #
    # Use it through Fledge::Config.load.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   # fledge.kdl:
    #   #   name "Cool App"
    #   #   kind windowed
    #   nodes = Fledge::Config::Document.read("path/to/project/fledge.kdl")
    #   nodes.list.last.name   # => "kind"
    #   nodes.list.last.where  # => "path/to/project/fledge.kdl: kind"
    #   nodes.list.last.values # => ["windowed"]
    #--
    # SPDX-SnippetEnd
    #++
    class Document
      # The nodes of the file at +path+, a Config::Nodes. Raises
      # Fledge::Error, naming the file, when it is not KDL 2, with the error
      # the ferro-kdl gem raises; naming the file and the first line that is
      # not UTF-8, when one isn't; and naming the node when it has a type
      # annotation.
      def self.read(path)
        # The gem loads with the first file read, so that a build of a
        # project with no fledge.kdl loads none of it.
        require "ferro/kdl"
        text = File.binread(path).force_encoding(Encoding::UTF_8)
        broken = text.lines.index { |line| !line.valid_encoding? }
        raise Error, "#{path}:#{broken + 1}: #{File.basename(path)} must be UTF-8 text, and this line is not" if broken

        Nodes.new(list: parse(text, path).map { |node| convert(node, path) }, file: path)
      end

      # The gem's nodes for +text+, read from +path+.
      private_class_method def self.parse(text, path) # :nodoc:
        ::Ferro::Kdl::KdlDocument.parse_v2(text).nodes
      rescue ::Ferro::Kdl::KdlError => e
        raise Error, "#{path}: this is not KDL 2: #{e.message}"
      end

      # The Config::Node for the gem's +node+, read from the file at
      # +path+, held by the nodes of +trail+.
      private_class_method def self.convert(node, path, trail = []) # :nodoc:
        name = node.name.value
        entries = node.entries
        values = entries.reject(&:name).map { |entry| plain(entry.value) }
        subject = Node.subject(name, values)
        children = (node.children&.nodes || []).map { |child| convert(child, path, [*trail, subject]) }
        converted = Node.new(name:, trail:, values:, properties: entries.filter_map { |entry| (key = entry.name) && [key.value, plain(entry.value)] }.to_h,
          children: Nodes.new(list: children, file: path), file: path)
        annotation = [node, *entries].filter_map(&:ty).first
        converted.refuse("has the type annotation (#{annotation.value}), which nothing in #{File.basename(path)} takes; leave it out") if annotation
        converted
      end

      # The Ruby value of the gem's +value+: a String, an Integer, a
      # Float, true, false, or nil.
      private_class_method def self.plain(value) # :nodoc:
        return value.as_string if value.is_string
        return value.as_integer if value.is_integer
        return value.as_float if value.is_float
        return value.as_bool if value.is_bool

        nil
      end
    end
  end
end
