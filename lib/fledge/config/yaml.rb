# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require "yaml"
require_relative "../error"
require_relative "node"
require_relative "nodes"

module Fledge
  class Config
    # A project's <tt>fledge.yml</tt>, the YAML file Fledge read before
    # <tt>fledge.kdl</tt>, read as the nodes <tt>fledge.kdl</tt> would hold
    # for it, so that Fledge::Config checks both alike.
    #
    # Each key becomes the node of its name, with hyphens for
    # underscores: a value or a list becomes the node's values, each entry
    # of +programs+ a +program+ node whose value is its +path+, each entry
    # of +file_associations+ a +file-association+ node whose value is its
    # +name+, a mapping under +macos+, +linux+, +ios+, or +android+ the
    # nodes in its braces, and the <tt>msix_</tt> keys under +windows+ an
    # +msix+ node. The nodes have no line, so a message names the file
    # alone.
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
    #   # fledge.yml:
    #   #   build_tools: true
    #   Fledge::Config::Yaml.nodes("path/to/project/fledge.yml").list.first.name # => "build-tools"
    #--
    # SPDX-SnippetEnd
    #++
    class Yaml
      # The keys of an entry of +file_associations+ that become the
      # nodes in a +file-association+ node's braces.
      LISTS = %w[extensions mime_types content_types].freeze

      # The nodes the YAML file at +path+ stands for, a Config::Nodes.
      # Raises Fledge::Error, naming the file, when it is not YAML, or not
      # a mapping.
      def self.nodes(path)
        data = read(path)
        raise Error, "#{path} must be a mapping of keys, such as name: Cool App" unless data.is_a?(Hash)

        Nodes.new(list: data.flat_map { |key, value| top(key.to_s, value, path) }, file: path)
      end

      private_class_method def self.read(path) # :nodoc:
        YAML.safe_load_file(path) || {}
      rescue Psych::Exception => e
        raise Error, "#{path} is not valid YAML: #{e.message}"
      end

      # The nodes the top-level +key+ and its +value+ stand for.
      private_class_method def self.top(key, value, path) # :nodoc:
        return [] if value.nil?

        case key
        when "programs" then list(value).map { |item| entry("program", item, "path", path) }
        when "file_associations" then list(value).map { |item| entry("file-association", item, "name", path) }
        when "macos", "linux", "ios", "android" then [block(key, value, path)]
        when "windows" then [windows(value, path)]
        else [node(key, list(value), path)]
        end
      end

      # The node for an entry of +programs+ or +file_associations+: its
      # +value+ key's value, its lists as nodes in braces, and the rest
      # as properties.
      private_class_method def self.entry(name, item, value, path) # :nodoc:
        return node(name, [item], path) unless item.is_a?(Hash)

        rest = item.except(value).transform_keys(&:to_s)
        children = rest.slice(*LISTS).map { |key, list| node(key, list(list), path) }
        properties = rest.except(*LISTS).transform_keys { |key| hyphenated(key) }
        node(name, [item[value]].compact, path, properties:, children:)
      end

      # The node for +key+'s mapping, its keys the nodes in its braces.
      private_class_method def self.block(key, value, path) # :nodoc:
        return node(key, [value], path) unless value.is_a?(Hash)

        node(key, [], path, children: value.map { |child, list| node(child.to_s, list(list), path) })
      end

      # The +windows+ node for its mapping: its <tt>msix_</tt> keys an
      # +msix+ node, with a +dependency+ node for each of
      # +msix_dependencies+.
      private_class_method def self.windows(value, path) # :nodoc:
        return node("windows", [value], path) unless value.is_a?(Hash)

        keys = value.transform_keys(&:to_s)
        msix = keys.select { |key, _| key.start_with?("msix_") }
        children = keys.reject { |key, _| key.start_with?("msix_") }.map { |key, child| node(key, list(child), path) }
        children << msix_node(msix, path) unless msix.empty?
        node("windows", [], path, children:)
      end

      # The +msix+ node for the <tt>msix_</tt> keys +msix+.
      private_class_method def self.msix_node(msix, path) # :nodoc:
        dependencies = list(msix["msix_dependencies"]).map do |item|
          item.is_a?(Hash) ? entry("dependency", item, "name", path) : node("dependency", [item], path)
        end
        properties = msix.except("msix_dependencies").transform_keys { |key| hyphenated(key.delete_prefix("msix_")) }.compact
        node("msix", [], path, properties:, children: dependencies)
      end

      # +value+ as a list: itself when it is one, empty for +nil+, or else
      # a list of it.
      private_class_method def self.list(value) # :nodoc:
        return value if value.is_a?(Array)

        value.nil? ? [] : [value]
      end

      # A node with no line, of +key+ hyphenated.
      private_class_method def self.node(key, values, path, properties: {}, children: []) # :nodoc:
        Node.new(name: hyphenated(key), line: nil, values: values.map { |value| value(value) }, properties: properties.transform_values { |value| value(value) },
          children: Nodes.new(list: children, file: path), file: path)
      end

      # +object+ as a node's value: itself when KDL could give it, or else,
      # for a mapping or a list where one value belongs, +nil+, which no
      # node takes.
      private_class_method def self.value(object) # :nodoc:
        case object
        when String, Numeric, true, false then object
        end
      end

      # +key+ with hyphens for underscores, as <tt>fledge.kdl</tt> names it.
      private_class_method def self.hyphenated(key) # :nodoc:
        key.tr("_", "-")
      end
    end
  end
end
