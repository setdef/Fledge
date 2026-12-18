# frozen_string_literal: true

require_relative "../command"
require_relative "../error"
require_relative "../xcode"

module Fledge
  class MobileProject
    # Runs the Xcode tools that finish the frameworks of an iOS project
    # (IOSFrameworks.xcframeworks), for all of them together: an app that
    # embeds a hundred of Ruby's extensions has two hundred frameworks,
    # and a process started for each of them, one after another, was most
    # of the time a project took to write.
    #
    # <tt>xcrun install_name_tool</tt> looks the tool up on every run, so
    # #install_names finds it once and runs it itself, AT_ONCE processes
    # at a time. Each edit rewrites a different binary, so none waits on
    # another. <tt>plutil -convert xml1</tt> takes any number of files and
    # converts each in place, so #convert_plists starts it once.
    # <tt>xcodebuild -create-xcframework</tt> writes one XCFramework a run
    # and takes about a second to start, so #create_xcframeworks runs it
    # AT_ONCE at a time too, each into a different folder.
    #
    # Use it from IOSFrameworks.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   tools = Fledge::MobileProject::IOSFrameworkTools.new
    #   tools.install_names([Fledge::MobileProject::IOSFrameworkTools::Edit.new("thing", binary, "@rpath/thing.framework/thing")])
    #   tools.convert_plists(["Frameworks/thing.xcframework/ios-arm64/thing.framework/Info.plist"])
    #--
    # SPDX-SnippetEnd
    #++
    class IOSFrameworkTools
      # How many <tt>install_name_tool</tt> or <tt>xcodebuild</tt> processes
      # run at once. The 98 frameworks of Ruby's extensions took 2.3 s at
      # four a time on a Mac with ten processors, against 6.9 s at one;
      # eight and sixteen took no less. Their 98 XCFrameworks took 71 s at
      # four a time on a busy Mac, against 271 s at one and 59 s at eight.
      AT_ONCE = 4

      # The install name +id+ to give the binary of the framework
      # +framework+, at the path +binary+.
      Edit = Data.define(:framework, :binary, :id)

      # The XCFramework of the framework +framework+ to write at +output+
      # from +folders+, its framework for each slice.
      Pack = Data.define(:framework, :folders, :output)

      # Gives each of +edits+' binaries its install name. Raises
      # Fledge::Error, naming the framework, for the first of +edits+ that
      # fails; the edits after the first failure to start are left unrun.
      def install_names(edits)
        return if edits.empty?

        tool = install_name_tool
        in_parallel(edits) do |edit|
          Command.run(tool, "-id", edit.id, edit.binary, install: Xcode::INSTALL)
        rescue Error => e
          raise Error, "#{edit.framework}: #{e.message}"
        end
      end

      # Converts each of the property lists at +paths+ to XML, in place,
      # with one <tt>plutil</tt>, which prints the path of each file it can't
      # convert. +paths+ are a project's frameworks' Info.plist files, a few
      # hundred of them at most, far under the length of a command that macOS
      # allows.
      def convert_plists(paths)
        return if paths.empty?

        Command.run("plutil", "-convert", "xml1", *paths, install: Xcode::INSTALL)
      end

      # Writes each of +packs+' XCFrameworks with <tt>xcodebuild
      # -create-xcframework</tt>. Raises Fledge::Error, naming the framework,
      # for the first of +packs+ that fails; the packs after the first
      # failure to start are left unwritten.
      def create_xcframeworks(packs)
        in_parallel(packs) do |pack|
          Command.run("xcodebuild", "-create-xcframework", *pack.folders.flat_map { |folder| ["-framework", folder] }, "-output", pack.output,
            install: Xcode::INSTALL)
        rescue Error => e
          raise Error, "#{pack.framework}: #{e.message}"
        end
      end

      # The path of Xcode's <tt>install_name_tool</tt>, found once.
      private def install_name_tool
        @install_name_tool ||= Command.read("xcrun", "--find", "install_name_tool", install: Xcode::INSTALL).strip
      end

      # Runs the block for each of +items+, AT_ONCE at a time, and raises
      # the Fledge::Error of the first of +items+, in order, that failed.
      private def in_parallel(items)
        errors = {} # : Hash[Integer, Error]
        queue = Queue.new
        items.each_with_index { |item, index| queue << [item, index] }
        queue.close
        Array.new([AT_ONCE, items.size].min) do
          Thread.new do
            while errors.empty? && (item, index = queue.pop)
              begin
                yield item
              rescue Error => e
                errors[index] = e
              end
            end
          end
        end.each(&:join)
        first = errors.keys.min
        raise errors.fetch(first) if first
      end
    end
  end
end
