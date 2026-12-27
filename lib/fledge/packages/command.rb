# frozen_string_literal: true

require_relative "../config"
require_relative "../error"

module Fledge
  class Packages
    # A command a package installs, and the Fledge::App::Program it runs.
    # An app of one program takes the word its users type already
    # (Fledge::App::Program#command), or else the package's name, and each
    # program of several has a name of its own.
    class Command < Data.define(:name, :program)
      ##
      # :attr_reader: name
      # The word a person types.

      ##
      # :attr_reader: program
      # The Fledge::App::Program it runs.

      # A word that every system's shell reads as itself.
      WORD = /\A[\p{Alnum}_][\p{Alnum}._+-]*\z/

      # The commands of the +package+ of +app+.
      def self.all(app, package)
        app.programs.map { |program| new(name: program.command || package, program:) }
      end

      # Raises Fledge::Error unless a person can type the command as one
      # word, saying which node of fledge.kdl, +asked_by+, asks for it.
      def check(app, asked_by: "packages")
        return if name.match?(WORD)

        raise Error, "#{File.join(app.root, Config::FILE)}: #{asked_by}: #{name.inspect} can't be a command, since a person can't type it " \
          "as one word on every system. Give the app a name without spaces, such as name \"#{name.downcase.scan(/\p{Alnum}+/).join('-')}\"" \
          "#{', as name= on its program node' if app.programs.size > 1}."
      end
    end
  end
end
