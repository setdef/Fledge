# frozen_string_literal: true

require_relative "../config"
require_relative "../error"
require_relative "../packages/command"

module Fledge
  module Deb
    # Where a console app's package puts the app, and how a person reaches
    # it: the folder under /usr/lib, and a link in /usr/bin for each of the
    # app's commands, which the launcher follows back to its folder. Only
    # the commands are linked, so the app's runtime stays off PATH.
    class Shell < Data.define(:package, :commands) # :nodoc:
      # A package's name (Debian Policy 5.6.7).
      PACKAGE = /\A[a-z0-9][a-z0-9+.-]+\z/

      # The words a command may not be, in any case, since its link or its
      # package would take the place of what a person's shell finds.
      RUBYS = %w[ruby gem bundle].freeze

      # The layout of the package of +app+, each of whose programs is a
      # command, named as the app's other packages name it. The package is
      # named for the first one, which is the app's main program, in lower
      # case with a hyphen for each underscore, which a package's name
      # can't hold. Raises Fledge::Error, saying what to write, for a
      # command that a shell or a package can't be named.
      def self.of(app)
        commands = app.programs.map { |program| command(app, program) }
        commands.each { |each| check(each, app) }
        new(package: package_of(commands.fetch(0), app), commands:)
      end

      private_class_method def self.command(app, program) # :nodoc:
        Packages::Command.new(name: program.command || unnamed(app, program), program:)
      end

      # The command of an app of one program with no name of its own: the
      # one its packages give, or else its program's file, which is what a
      # person installs from the app's archive.
      private_class_method def self.unnamed(app, program) # :nodoc:
        names = app.config.packages&.command_names || []
        return names.first || program.name if names.size < 2

        refuse(app, "the app's packages give it different names, #{names.join(' and ')}, so a .deb can't take one. " \
          "Give the app a name, such as name \"#{names.first}\".")
      end

      private_class_method def self.check(command, app) # :nodoc:
        command.check(app, asked_by: "installers")
        return unless RUBYS.include?(command.name.downcase)

        refuse(app, "a .deb can't install a command named #{command.name}, which would stand in for the " \
          "#{command.name.downcase} that a person's shell finds. Give the app another name.")
      end

      private_class_method def self.package_of(command, app) # :nodoc:
        package = command.name.downcase.tr("_", "-")
        return package if package.match?(PACKAGE)

        refuse(app, "#{command.name.inspect} can't name a Debian package, which takes two or more ASCII letters, digits, " \
          "underscores, plus signs, hyphens, and periods, a letter or digit first. Give the app such a name, such as name \"greet\".")
      end

      private_class_method def self.refuse(app, why) # :nodoc:
        raise Error, "#{File.join(app.root, Config::FILE)}: installers: #{why}"
      end

      # Where the file at +path+ in the app's folder is installed.
      def place(path)
        File.join("usr/lib", package, path).delete_suffix("/")
      end

      # Puts into +tree+ the link of each command, relative, as Debian
      # Policy 10.5 asks of a link within /usr.
      def add(tree)
        commands.each { |command| tree.link("usr/bin/#{command.name}", "../lib/#{package}/#{command.program.name}") }
      end
    end
  end
end
