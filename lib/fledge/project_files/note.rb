# frozen_string_literal: true

require_relative "../config"

module Fledge
  class ProjectFiles
    # What a build tells the person who runs it of the files git ignores:
    # which it left out, and which it shipped though nobody listed them.
    #
    # An app that lacks a file works on its developer's computer and fails
    # on somebody else's, so the note gives names, in a line each kind.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   note = Fledge::ProjectFiles::Note.new
    #   note.ship("Gemfile.lock")
    #   note.lines # => ["Shipping Gemfile.lock, which git ignores, because the app can't run without it"]
    #--
    # SPDX-SnippetEnd
    #++
    class Note
      # The most names a line lists.
      SHOWN = 10

      # The names of +paths+ as a person reads them, the nearest the
      # project's root first, and the rest counted once there are more than
      # SHOWN.
      def self.listed(paths)
        names = paths.map(&:b).sort_by { |path| [path.chomp("/").count("/"), path] }.map { |path| readable(path) }
        shown = names.shift(SHOWN)
        shown << "#{names.size} more" if names.any?
        Config::Node.sentence(shown)
      end

      # +path+, or, when it holds a character a terminal acts on or shows as
      # nothing, such as one that turns the text after it around, +path+ as
      # Ruby writes it: a name is somebody else's text.
      private_class_method def self.readable(path) # :nodoc:
        text = path.dup.force_encoding(Encoding::UTF_8)
        return text if text.valid_encoding? && text.match?(/\A[[:print:]&&\P{Cf}]+\z/)

        text.inspect.gsub(/\p{Cf}/) { |character| format('\u%04X', character.ord) }
      end

      # Creates a note of nothing.
      def initialize
        @left_out = [] # : Array[String]
        @shipped = [] # : Array[String]
      end

      # Notes that +path+ stays out of the app.
      def leave_out(path)
        @left_out << path
      end

      # Notes that +path+ ships, since the app can't run without it.
      def ship(path)
        @shipped << path
      end

      # The note, a line for each kind of file there is.
      def lines
        [shipped, left_out].compact
      end

      private def shipped
        return if @shipped.empty?

        "Shipping #{Note.listed(@shipped)}, which git ignores, because the app can't run without #{@shipped.one? ? 'it' : 'them'}"
      end

      private def left_out
        return if @left_out.empty?

        "Leaving out what git ignores: #{Note.listed(@left_out)}. If the app needs one, name it in #{Config::FILE}, as in ship-ignored \"public/assets\""
      end
    end
  end
end
