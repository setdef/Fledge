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

      # The words a command may not be, in any case, where nothing but the
      # app decides what they are, since it would take the place of what a
      # person's shell finds.
      RUBYS = %w[ruby gem bundle].freeze

      # The commands of the +package+ of +app+.
      def self.all(app, package)
        app.programs.map { |program| new(name: program.command || package, program:) }
      end

      # The commands of +app+ where no registry has a name for it, as in
      # +installer+ (<tt>"a .deb"</tt>), which +asked_by+, a node of
      # <tt>fledge.kdl</tt>, asks for. An app of one program with no name of
      # its own takes the one its packages give, or else its program's file,
      # which is what a person installs from the app's archive. Raises
      # Fledge::Error, saying what to write, for commands that +installer+
      # can't install.
      def self.unregistered(app, asked_by:, installer:)
        commands = app.programs.map { |program| new(name: program.command || packaged_name(app, asked_by, installer) || program.name, program:) }
        commands.each do |command|
          command.check(app, asked_by:)
          next unless RUBYS.include?(command.name.downcase)

          refuse(app, asked_by, "#{installer} can't install a command named #{command.name}, which would stand in for the " \
            "#{command.name.downcase} that a person's shell finds. Give the app another name.")
        end
      end

      private_class_method def self.packaged_name(app, asked_by, installer) # :nodoc:
        names = app.config.packages&.command_names || []
        return names.first if names.size < 2

        refuse(app, asked_by, "the app's packages give it different names, #{names.join(' and ')}, so #{installer} can't take one. " \
          "Give the app a name, such as name \"#{names.first}\".")
      end

      private_class_method def self.refuse(app, asked_by, why) # :nodoc:
        raise Error, "#{File.join(app.root, Config::FILE)}: #{asked_by}: #{why}"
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
