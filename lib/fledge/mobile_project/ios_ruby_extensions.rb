# frozen_string_literal: true

require "fileutils"
require_relative "../error"
require_relative "ios_frameworks"

module Fledge
  class MobileProject
    # Puts the iOS runtime's own extensions into the Xcode project, each
    # in a framework of its own, and a link at each path where Ruby looks
    # for it, so that Ruby loads and records each at the path a desktop
    # has.
    #
    # The runtime's Ruby is Outfit's, OutfittedRuby.xcframework, whose
    # each slice holds its extensions as dynamic libraries at their paths
    # under <tt>lib/ruby</tt>, and LINKS, a line for each path: the name
    # of the extension's framework, a tab, and the path under the slice.
    # Each framework is made as a library for Ruby's ffi is
    # (IOSFrameworks.xcframeworks), but with the XCFramework's Info.plist
    # that the runtime's build had Xcode write for it, which Fledge's
    # runtime keeps in INDEXES, beside Fledge's own XCFramework, since
    # Outfit's release has none; and each listed file becomes a relative
    # link to its framework's binary in the app (IOSFrameworks.target).
    # Its first line names Ruby's own library, at libdir/LIBRUBY_SO
    # (<tt>lib/libruby.dylib</tt>), under LIBRARY: that path too
    # becomes a link, to OutfittedRuby.framework's binary, so the library is
    # where RbConfig says, as under <tt>ruby main.rb</tt>, and the app
    # holds no loose copy, which iOS would refuse. An extension that links a library Apple asks a privacy manifest of,
    # as OpenSSL's does, has that library's own manifest in each slice's
    # PRIVACY folder, as NAME.xcprivacy, which its framework carries as
    # PrivacyInfo.xcprivacy, as CPython's iOS build moves MODULE.xcprivacy
    # into a module's framework (Apple/testbed/Python.xcframework/build/
    # utils.sh at v3.14.0, lines 63 to 112). The runtime keeps it beside
    # its list rather than beside the file, so that Ruby's tree holds
    # what a desktop's does.
    #
    # Use it from MobileProject::IOS, once the runtime is in the project.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   extensions = Fledge::MobileProject::IOSRubyExtensions.new(File.join(project, "OutfittedRuby.xcframework"),
    #     indexes: File.join(project, "FledgeRuby.xcframework", "fledge.xcframeworks"))
    #   extensions.call(project, identifier: "com.example.Hello", version: "1.0.0") # => ["outfittedrubyext.etc.bundle", ...]
    #   extensions.link
    #--
    # SPDX-SnippetEnd
    #++
    class IOSRubyExtensions
      # The list in each slice of the runtime's extensions, as Outfit's
      # release has it.
      LINKS = "outfit.links"

      # The folder in each slice of the extensions' privacy manifests.
      PRIVACY = "privacy"

      # The folder, in Fledge's XCFramework, of the Info.plist
      # <tt>xcodebuild -create-xcframework</tt> wrote for each extension's
      # XCFramework when the runtime was built, as NAME.plist.
      INDEXES = "fledge.xcframeworks"

      # The framework of Ruby's own in each slice of a runtime whose Ruby
      # is dynamic.
      RUBY = "OutfittedRuby.framework"

      # The name under which LINKS lists Ruby's own library, at
      # libdir/LIBRUBY_SO, where RbConfig names it: the framework the
      # runtime holds already, so its line makes a link and no framework.
      LIBRARY = File.basename(RUBY, ".framework")

      # The folder of the Info.plist files that Fledge's runtime made for
      # the extensions' XCFrameworks (INDEXES).
      attr_reader :indexes

      # [runtime] The runtime's Ruby, Outfit's XCFramework, in the project.
      # [indexes] The folder of the Info.plist files that the runtime's
      #           build made for each extension's XCFramework (INDEXES).
      def initialize(runtime, indexes:)
        @runtime = runtime
        @indexes = indexes
      end

      # Whether the runtime's Ruby is a dynamic framework, which the app
      # embeds, rather than a static library.
      def dynamic?
        slices.any? { |slice| File.directory?(File.join(@runtime, slice, RUBY)) }
      end

      # Each extension's framework by its name, with its file in each
      # slice. Raises Fledge::Error when the slices list different ones.
      def frameworks
        lines = listed
        names = lines.transform_values { |paths| (paths.keys - [LIBRARY]).sort }
        raise Error, "the iOS runtime's slices list different extensions: #{names.map { |slice, list| "#{slice} #{list.join(', ')}" }.join(', ')}" if
          names.values.uniq.size > 1

        (names.values.first || []).to_h do |name|
          [name, lines.to_h { |slice, paths| [slice, File.join(@runtime, slice, paths.fetch(name).first.to_s)] }]
        end
      end

      # The privacy manifest of the framework +name+ in each slice that
      # keeps one.
      def manifests(name)
        slices.to_h { |slice| [slice, File.join(@runtime, slice, PRIVACY, "#{name}.xcprivacy")] }.select { |_slice, path| File.file?(path) }
      end

      # The Info.plist the runtime's build made for the XCFramework of the
      # framework +name+, if it made one.
      def index(name)
        path = File.join(@indexes, "#{name}.plist")
        path if File.file?(path)
      end

      # Writes each framework's XCFramework into +project+, for an app
      # whose bundle identifier is +identifier+ and bundle version
      # +version+, and returns their names.
      def call(project, identifier:, version:)
        found = frameworks
        IOSFrameworks.xcframeworks(project, found.map { |name, files| xcframework(name, files) }, identifier:, version:)
        found.keys
      end

      # Writes, in each slice, a link at each listed path to its
      # framework's binary in the app, in place of the file there.
      def link
        listed.each do |slice, paths|
          paths.each do |name, list|
            list.each do |path|
              at = File.join(@runtime, slice, path)
              FileUtils.rm_f(at)
              File.symlink(IOSFrameworks.target(path, name), at)
            end
          end
        end
      end

      # The IOSFrameworks::Framework of the framework +name+, whose file in
      # each slice is at the path +files+ gives.
      private def xcframework(name, files)
        IOSFrameworks::Framework.new(name, files, manifests(name), index(name))
      end

      # The runtime's slices that hold Ruby.
      private def slices
        IOSFrameworks::PLATFORMS.keys.select { |slice| File.directory?(File.join(@runtime, slice)) }
      end

      # Each slice's LINKS, as the paths listed for each name, for the
      # slices that have one.
      private def listed
        @listed ||= slices.filter_map do |slice|
          file = File.join(@runtime, slice, LINKS)
          next unless File.file?(file)

          paths = Hash.new { |hash, name| hash[name] = [] } # : Hash[String, Array[String]]
          File.foreach(file, chomp: true) do |line|
            name, path = line.split("\t", 2)
            paths[name.to_s] << path.to_s if path
          end
          [slice, paths]
        end.to_h
      end
    end
  end
end
