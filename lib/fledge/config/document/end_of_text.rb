# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require "kdl"

module Fledge
  class Config
    class Document
      #--
      # SPDX-SnippetBegin
      # SPDX-License-Identifier: MIT
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-SnippetComment: KdlLines::EndOfText, from setdef's Proof
      #   (lib/proof/kdl_lines/end_of_text.rb), adapted: it raises an
      #   Unterminated of its own, which Mender tells from the gem's
      #   other refusals, where Proof's raises the gem's ParseError at
      #   the tokenizer's line and column.
      #++
      # A guard on the +kdl+ gem's tokenizer, which refuses to read past
      # the end of the text.
      #
      # The gem's tokenizer reads nothing and moves on for ever inside a
      # block comment with no end. The gem makes more than one tokenizer
      # in a parse, and the one for a continued line is made inside the
      # gem, so this module is prepended to <tt>KDL::Tokenizer</tt> itself,
      # when Fledge first reads a <tt>fledge.kdl</tt>, and every tokenizer
      # the gem builds has it.
      module EndOfText
        # The text not run off the end of, as the gem's tokenizer does
        # inside a block comment with no end.
        class Unterminated < ::KDL::ParseError; end

        # How far past the end of the text the tokenizer looks: at most
        # four characters ahead, so a read further on has run off the end.
        REACH = 8
        private_constant :REACH

        # The character at +index+, as the gem's tokenizer reads one.
        def [](index)
          raise Unterminated, "Unterminated multi-line comment" if index > @str.length + REACH

          super
        end
      end
      #--
      # SPDX-SnippetEnd
      #++
    end
  end
end

KDL::Tokenizer.prepend(Fledge::Config::Document::EndOfText)
