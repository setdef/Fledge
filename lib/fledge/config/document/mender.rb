# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require "kdl"

module Fledge
  class Config
    class Document
      # KDL 2 text, made one the +kdl+ gem 2.2.0 reads as KDL 2 does.
      #
      # The gem refuses a space or a comment after a block's closing
      # brace, though KDL 2 allows both before the end of the node, and
      # reads for ever inside a block comment with no end. This class
      # reads the text once with the gem's tokenizer, which is public,
      # refusing the comment with no end, and gives back the text without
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

        # The text not run off the end of, as the gem's tokenizer does
        # inside a block comment with no end.
        class Unterminated < ::KDL::ParseError; end

        # A token the gem's tokenizer read: its type, and the index in the
        # text where it begins and where it ends.
        Span = Data.define(:type, :from, :to)

        #--
        # SPDX-SnippetBegin
        # SPDX-License-Identifier: MIT
        # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
        # SPDX-SnippetComment: KdlLines::EndOfText, from setdef's Proof
        #   (lib/proof/kdl_lines/end_of_text.rb), adapted: a subclass of the
        #   gem's tokenizer in place of a module the gem's tokenizer
        #   prepends, which raises an Unterminated of its own and reads the
        #   text's length from its own instance variable.
        #++
        # The gem's tokenizer, which refuses to read past the end of the
        # text.
        class Tokenizer < ::KDL::Tokenizer
          # How far past the end of the text the tokenizer looks: at most
          # four characters ahead, so a read further on has run off the
          # end.
          REACH = 8

          # The text to read.
          def initialize(text)
            super
            @limit = text.length + REACH
          end

          # The character at +index+, as the gem's tokenizer reads one.
          def [](index)
            raise Unterminated, "Unterminated multi-line comment" if index > @limit

            super
          end
        end
        #--
        # SPDX-SnippetEnd
        #++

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
          tokenizer = Tokenizer.new(@text)
          Enumerator.new { |spans| spans << span(tokenizer) until tokenizer.done? }.to_a
        end

        # The next token of +tokenizer+.
        private def span(tokenizer)
          from = tokenizer.index
          type, = begin
            tokenizer.next_token
          rescue Unterminated
            refuse_comment(from)
          end
          Span.new(type:, from:, to: tokenizer.index)
        end

        # Raises KDL::ParseError for the block comment that begins at or
        # after +from+, where it begins.
        private def refuse_comment(from)
          at = @text.index("/*", from).to_i
          before = @text[0, at].to_s
          raise ::KDL::ParseError.new("Unterminated multi-line comment", nil, before.count("\n") + 1, at - (before.rindex("\n") || -1))
        end
      end
    end
  end
end
