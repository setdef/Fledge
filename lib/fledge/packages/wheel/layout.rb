# frozen_string_literal: true

require_relative "../package"

require_relative "../packed_file"
require_relative "../python_starter"
require_relative "../shell_starter"

module Fledge
  class Packages
    class Wheel < Package
      # Where a wheel for macOS or Linux holds the app and its commands:
      # the app in the environment's lib folder, outside Python's own
      # folders, so that pip compiles none of the project's files as
      # modules, and each command a shell script.
      class UnixLayout
        # The layout of the package of +name+, such as fledge_app_alibi,
        # whose files are all under +root+, such as alibi-1.2.3.
        def initialize(root, name)
          @root = root
          @name = name
        end

        # The folder of the wheel that holds the app folder.
        def app_folder
          "#{@root}.data/data/lib/#{@name}"
        end

        # The files that make +commands+ of the programs on +platform+.
        def commands(commands, platform)
          commands.map do |command|
            starter = ShellStarter.new(@name, platform.executable(command.program.name))
            PackedFile.of("#{@root}.data/scripts/#{command.name}", starter.source, executable: true)
          end
        end
      end

      # Where a wheel for Windows holds them: the app in a Python package of
      # its own, whose functions pip makes programs for.
      class WindowsLayout
        # The layout of the package of +name+ whose dist-info is under
        # +root+.
        def initialize(root, name)
          @root = root
          @name = name
        end

        # The folder of the wheel that holds the app folder.
        def app_folder
          "#{@name}/libexec"
        end

        # The files that make +commands+ of the programs on +platform+.
        def commands(commands, platform)
          starter = PythonStarter.new(commands.map { |command| platform.executable(command.program.name) })
          entry_points = commands.each_with_index.map { |command, index| "#{command.name} = #{@name}:#{starter.function(index)}\n" }
          [
            PackedFile.of("#{@name}/__init__.py", starter.source),
            PackedFile.of("#{@root}.dist-info/entry_points.txt", "[console_scripts]\n#{entry_points.join}"),
          ]
        end
      end
    end
  end
end
