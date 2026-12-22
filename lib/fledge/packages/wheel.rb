# frozen_string_literal: true

require_relative "../version"
require_relative "linkless_folder"
require_relative "package"
require_relative "python_version"
require_relative "wheel/archive"
require_relative "wheel/layout"
require_relative "wheel/metadata"

module Fledge
  class Packages
    # A wheel for one platform that holds the app folder, with a command
    # for each program, which pip, pipx, and uv install.
    class Wheel < Package
      # The file of the project whose text is the package's page.
      README = "README.md"

      # Raises Fledge::Error unless PyPI can take the wheel, saying what to write.
      def check
        super
        unless version
          refuse("pypi can't take version #{identity.version.inspect}: PyPI has a, b, rc, and dev prereleases, and post releases. " \
            "Write one of those, such as version \"2.0.0-beta.1\" in #{Config::FILE}.")
        end
        readme
      end

      # A glob that matches the wheel an earlier build of the same platform
      # and version wrote.
      def file_patterns
        version ? [file_name("*")] : []
      end

      # Writes the wheel of the built app's +folder+ beside it, and returns
      # its path in an Array. +glibc+ is the oldest glibc the app runs on,
      # on Linux with glibc.
      def write(folder, work:, glibc: nil)
        path = File.join(File.dirname(folder), file_name(glibc.to_s))
        Archive.new(path, info: "#{root}.dist-info").write(files(folder, glibc.to_s))
        [path]
      end

      private def files(folder, glibc)
        layout = (@platform.windows? ? WindowsLayout : UnixLayout).new(root, "fledge_app_#{distribution}")
        app = LinklessFolder.new(folder).files.map { |file| file.with(path: "#{layout.app_folder}/#{file.path}") }
        [*app, *layout.commands(commands, @platform), *info(glibc)]
      end

      private def info(glibc)
        wheel = "Wheel-Version: 1.0\nGenerator: fledge (#{VERSION})\nRoot-Is-Purelib: false\nTag: py3-none-#{tag(glibc)}\n"
        metadata = Metadata.new(name: @name, version: version.to_s, identity:, readme:)
        [PackedFile.of("#{root}.dist-info/METADATA", metadata.to_s), PackedFile.of("#{root}.dist-info/WHEEL", wheel)]
      end

      private def version
        PythonVersion.of(identity.version)
      end

      # The name as a wheel's file name writes it (the Python Packaging
      # User Guide, "Binary distribution format").
      private def distribution
        @name.downcase.gsub(/[-_.]+/, "_")
      end

      private def root
        "#{distribution}-#{version}"
      end

      private def file_name(glibc)
        "#{root}-py3-none-#{tag(glibc)}.whl"
      end

      # The platform tag (the Python Packaging User Guide, "Platform
      # compatibility tags"). A musllinux_1_2 wheel is for every musl from
      # 1.2.
      private def tag(glibc)
        processor = @platform.cpu
        return (processor == "x86_64") ? "win_amd64" : "win_arm64" if @platform.windows?
        return "macosx_#{@platform.macos_minimum.to_s.tr('.', '_')}_arm64" if @platform.os == "darwin"
        return "musllinux_1_2_#{processor}" if @platform.musl?

        "manylinux_#{glibc.tr('.', '_')}_#{processor}"
      end

      private def readme
        path = File.join(@app.root, README)
        return nil unless File.file?(path)

        text = File.read(path, encoding: Encoding::UTF_8)
        refuse("pypi takes #{README} as the package's page, which must be UTF-8") unless text.valid_encoding?

        text
      end
    end
  end
end
