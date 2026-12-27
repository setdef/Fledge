# frozen_string_literal: true

require_relative "../config"
require_relative "../error"
require_relative "../packages/command"

module Fledge
  module LinuxPackage
    # Where a console app's package puts the app, and how a person reaches
    # it: the folder under /usr/lib, and a link in /usr/bin for each of the
    # app's commands, which the launcher follows back to its folder. Only
    # the commands are linked, so the app's runtime stays off PATH.
    class Shell < Data.define(:package, :commands) # :nodoc:
      # A package's name, as Debian Policy 5.6.7 allows one. Red Hat's
      # package manager takes each of these names too, and an app has one
      # name in both.
      PACKAGE = /\A[a-z0-9][a-z0-9+.-]+\z/

      # What a package needs, as a gem does, for apt and dnf to tell, and a
      # project may leave unsaid: each node of fledge.kdl, what Identity
      # calls it, and an example.
      ABOUT = {
        "description" => [:description, "Keeps your notes"],
        "publisher" => [:publisher, "Example, Inc."],
      }.freeze

      # The layout of the package of +app+, each of whose programs is a
      # command, named as the app's other packages name it. The package is
      # named for the first one, which is the app's main program, in lower
      # case with a hyphen for each underscore, which a package's name
      # can't hold. Raises Fledge::Error, saying what to write, for a
      # command that a shell or a package can't be named, and for a project
      # that lacks what a package needs (ABOUT).
      def self.of(app)
        commands = Packages::Command.unregistered(app, asked_by: "installers", installer: "a package")
        package = package_of(commands.fetch(0), app)
        check_about(app)
        new(package:, commands:)
      end

      private_class_method def self.check_about(app) # :nodoc:
        identity = app.identity
        unsaid = ABOUT.reject { |_, (value, _)| identity.public_send(value) }
        return if unsaid.empty?

        nodes = unsaid.map { |node, (_, example)| "#{node} #{example.inspect}" }
        refuse(app, "a package says what the app is and who publishes it, and the project doesn't. " \
          "Write #{nodes.join(' and ')}.")
      end

      private_class_method def self.package_of(command, app) # :nodoc:
        package = command.name.downcase.tr("_", "-")
        return package if package.match?(PACKAGE)

        refuse(app, "#{command.name.inspect} can't name a package, which takes two or more ASCII letters, digits, " \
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
