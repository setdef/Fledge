# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require "kdl"
require_relative "end_of_text"

module Fledge
  class Config
    class Document
      # KDL 2 text, made one the +kdl+ gem 2.2.0 reads as KDL 2 does.
      #
      # The gem refuses a space or a comment after a block's closing
      # brace, though KDL 2 allows both before the end of the node, and
      # reads for ever inside a block comment with no end, which
      # EndOfText refuses. This class reads the text once with the gem's
      # tokenizer, which is public, so that the comment with no end is
      # refused where it begins, and gives back the text without
      # the space after a closing brace that ends a node. The gem then
      # parses that text through its public interface (KDL.parse).
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   Fledge::Config::Document::Mender.new("macos {\n    build \"1\"\n} // the build\n").text
      #   # => "macos {\n    build \"1\"\n}\n"
      #--
      # SPDX-SnippetEnd
      #++
      class Mender
        # The tokens that end a node.
        ENDS = %i[NEWLINE EOF SEMICOLON].freeze

        # A token the gem's tokenizer read: its type, and the index in the
        # text where it begins and where it ends.
        Span = Data.define(:type, :from, :to)

        # Reads +text+, KDL 2.
        def initialize(text)
          @text = text.delete_prefix("\uFEFF")
        end

        # The text without the space, and the comments, that follow a
        # closing brace which ends its node. Raises KDL::ParseError, with
        # the line and column the comment begins at, for a block comment
        # with no end, and for what the gem's tokenizer refuses.
        def text
          mended = +@text
          dropped.reverse_each { |space| mended.slice!(space.from, space.to - space.from) }
          mended
        end

        # The space after each closing brace that ends a node.
        private def dropped
          spans.each_cons(3).filter_map do |window|
            before, space, after = window.fetch(0), window.fetch(1), window.fetch(2)
            space if before.type == :RBRACE && space.type == :WS && ENDS.include?(after.type)
          end
        end

        # Each token the gem's tokenizer reads, with where it begins and
        # ends in the text.
        private def spans
          tokenizer = ::KDL::Tokenizer.new(@text)
          Enumerator.new { |spans| spans << span(tokenizer) until tokenizer.done? }.to_a
        end

        # The next token of +tokenizer+.
        private def span(tokenizer)
          from = tokenizer.index
          type, = begin
            tokenizer.next_token
          rescue EndOfText::Unterminated
            refuse_comment(from)
          end
          Span.new(type:, from:, to: tokenizer.index)
        end

        # Raises KDL::ParseError for the block comment with no end that
        # begins at or after +from+, where it begins.
        private def refuse_comment(from)
          at = unended_comment_at(from)
          before = @text[0, at].to_s
          raise ::KDL::ParseError.new("Unterminated multi-line comment", nil, before.count("\n") + 1, at - (before.rindex("\n") || -1))
        end

        # Where the outermost block comment with no end begins, at or
        # after +from+: the comments before it, nested or not, end.
        private def unended_comment_at(from)
          begun = [] # : Array[Integer]
          index = from
          while (at = @text.index(%r{/\*|\*/}, index))
            if @text[at, 2] == "/*"
              begun.push(at)
            else
              begun.pop
            end
            index = at + 2
          end
          begun.first.to_i
        end
      end
    end
  end
end
