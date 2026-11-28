# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require "kdl"

module Fledge
  class Config
    class Document
      # A name or a string the parser read, with the line it began on.
      class Word < String
        # The line the word began on.
        attr_reader :line

        # +text+, read from +line+.
        def initialize(text, line)
          super(text)
          @line = line
        end
      end

      # The gem's tokenizer, which refuses to read past the end of the
      # text, as it does inside a block comment with no end.
      class Tokenizer < ::KDL::Tokenizer
        # How far past the end of the text the tokenizer looks: at most
        # four characters ahead, so a read further on has run off the end.
        REACH = 8

        # The character at +index+, as the gem's tokenizer reads one.
        def [](index)
          raise_error("Unterminated multi-line comment") if index > @str.length + REACH

          super
        end
      end

      # The gem's KDL 2 parser, which gives each name and string the line
      # it began on, and reads a space after a block's closing brace as
      # KDL 2 does.
      class Parser < ::KDL::Parser
        # The tokens whose value is a name or a string.
        WORDS = %i[IDENT STRING RAWSTRING].freeze

        # The tokens that end a node.
        ENDS = %i[NEWLINE EOF SEMICOLON].freeze

        # A parser that keeps type annotations as written.
        def initialize
          super(parse_types: false)
          @held = []
          @after_brace = false
        end

        # The document in +text+, a KDL::Document.
        def parse(text)
          @tokenizer = Tokenizer.new(text)
          check_version
          do_parse
        end

        private def next_token
          token = after_brace(@held.shift || super)
          @after_brace = token.first == :RBRACE
          type, read = token
          return token unless WORDS.include?(type)

          [type, ::KDL::Tokenizer::Token.new(type, Word.new(read.value.to_s, read.line), read.line, read.column, read.meta)]
        end

        # The gem's grammar reads a space after a block's closing brace as
        # the start of another block, and refuses the end of the node that
        # follows. The space says nothing there, so it is dropped before an
        # end of the node, and kept before anything else.
        private def after_brace(token)
          return token unless @after_brace && token.first == :WS

          following = @tokenizer.next_token
          return following if ENDS.include?(following.first)

          @held << following
          token
        end
      end
    end
  end
end
