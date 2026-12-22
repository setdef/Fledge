# frozen_string_literal: true

require_relative "../error"
require_relative "packed_file"
require_relative "shared_libraries"

module Fledge
  class Packages
    # The files of an app folder as a package that can't hold a symbolic
    # link holds them: npm drops each link as it unpacks a package, and pip
    # writes each entry of a wheel as a file. A link becomes a copy of what
    # it leads to, but for the links of the runtime's libraries
    # (SharedLibraries).
    class LinklessFolder
      # The app folder at +folder+.
      def initialize(folder)
        @folder = folder
      end

      # Every file of the folder, as a PackedFile whose path is relative to
      # it. Raises Fledge::Error for a link that leads out of the app, to a
      # folder it is in, or to nothing, and names it.
      def files
        libraries = SharedLibraries.new(@folder).files
        walked = walk("", [File.realpath(@folder)]).reject { |file| libraries.key?(file.path) }
        [*walked, *libraries.values.compact].sort_by(&:path)
      end

      # The files below +relative+, inside the folders whose real paths are
      # +within+.
      private def walk(relative, within)
        Dir.children(File.join(@folder, relative)).flat_map do |child|
          path = relative.empty? ? child : "#{relative}/#{child}"
          full = File.join(@folder, path)
          target = File.symlink?(full) ? follow(path, within) : full
          next walk(path, [*within, File.realpath(target)]) if File.directory?(target)

          [PackedFile.new(path:, mode: File.executable?(target) ? 0o755 : 0o644, source: target, content: nil)]
        end
      end

      private def follow(path, within)
        link = File.join(@folder, path)
        target = File.realpath(link)
        refuse(path, "out of the app") unless target.start_with?("#{within.first}/") || target == within.first
        refuse(path, "to a folder it is in") if within.include?(target)

        target
      rescue Errno::ENOENT, Errno::ELOOP
        refuse(path, "to nothing")
      end

      private def refuse(path, where)
        raise Error, "#{path} in the app is a symbolic link that leads #{where}, and a package can't hold a link. " \
          "Replace it with the file or folder it should be."
      end
    end
  end
end
