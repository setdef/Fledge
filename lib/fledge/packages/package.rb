# frozen_string_literal: true

require_relative "../config"
require_relative "../error"
require_relative "command"

module Fledge
  class Packages
    # One package manager's package of an app, for one platform, under the
    # name the app has in that registry. A subclass writes its format.
    class Package
      # The package named +name+ of +app+, built for +platform+.
      def initialize(app, platform, name)
        @app = app
        @platform = platform
        @name = name
      end

      # Raises Fledge::Error unless the package's registry can take it,
      # saying what to write.
      def check
        commands.each { |command| command.check(@app) }
      end

      private def refuse(message)
        raise Error, "#{File.join(@app.root, Config::FILE)}: packages: #{message}"
      end

      private def identity
        @app.identity
      end

      private def commands
        Command.all(@app, @name)
      end
    end
  end
end
