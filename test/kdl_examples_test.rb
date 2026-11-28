# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require_relative "test_helper"
require "open3"

# The docs' examples of fledge.kdl are KDL 2 that fledge reads: each
# fenced kdl block in a page parses, and names at its top only nodes
# Fledge::Config knows. A block may be a part of a file, so the rules
# between nodes, such as that installers need a windowed app, are the
# reference's to state and Fledge::Config's tests to check.
class KdlExamplesTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  # Every fenced kdl block of the Markdown pages git tracks, as
  # [page, line, text], with the block's indentation taken off.
  def blocks
    pages, status = Open3.capture2("git", "ls-files", "-z", "--", "*.md", chdir: ROOT)
    assert_predicate status, :success?
    pages.split("\0").flat_map do |page|
      lines = File.readlines(File.join(ROOT, page))
      lines.each_index.filter_map do |index|
        indent = lines[index][/\A( *)```kdl\s*\z/, 1] or next
        body = lines[(index + 1)..].take_while { |line| line.strip != "```" }
        [page, index + 1, body.map { |line| line.delete_prefix(indent) }.join]
      end
    end
  end

  def test_every_kdl_example_in_the_docs_is_a_fledge_kdl_fledge_reads
    found = blocks
    assert_operator found.size, :>, 20, "the reference alone has more examples than this"
    Dir.mktmpdir do |dir|
      path = File.join(dir, "fledge.kdl")
      found.each do |page, line, text|
        File.write(path, text)
        nodes = Fledge::Config::Document.read(path)
        unknown = nodes.list.map(&:name) - Fledge::Config::NODES
        assert_empty unknown, "#{page}:#{line}"
      rescue Fledge::Error => e
        flunk "#{page}:#{line}: #{e.message}"
      end
    end
  end
end
