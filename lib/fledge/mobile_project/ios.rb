# frozen_string_literal: true

require "fileutils"
require "json"
require_relative "../icon"
require_relative "../binary"
require_relative "../mac_bundle"
require_relative "ios_entries"
require_relative "ios_libraries"
require_relative "ios_xcodegen"
require_relative "ios_xcode_project"

module Fledge
  class MobileProject
    # An app's Xcode project for iPhone and iPad, as Fledge::MobileProject
    # describes it.
    #
    # Fledge writes <tt>NAME.xcodeproj</tt> from its template
    # (IOSXcodeProject), with the app's name, identifier, version, and
    # build number. A host with a <tt>project.yml</tt> gets XcodeGen's
    # project instead, as Tauri's iOS projects are (IOSXcodeGen): Fledge
    # writes XcodeGen's spec of its part of the project, SPEC, which the
    # host's <tt>project.yml</tt> includes, holding only what the host
    # adds. Beside the project go the
    # runtime's Outfit's <tt>OutfittedRuby.xcframework</tt>,
    # whose slices each hold the Ruby they run; the runtime's
    # <tt>FledgeRuby/</tt>, the C of the embedding API, which the project
    # compiles into the framework FledgeRuby; SCRIPT, the build phase that
    # copies Ruby and ROOT into the app's bundle for the SDK it builds for
    # and makes each library a framework; the gems' libraries, in
    # IOSLibraries::FOLDER; the host app,
    # <tt>Host/main.m</tt>, with its <tt>Info.plist</tt> and its privacy
    # manifest; and, when <tt>fledge.kdl</tt> names an icon, an asset
    # catalog whose app icon is <tt>ICON-1024.png</tt>, from which Xcode
    # makes the rest.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::MobileProject::IOS.new(app:, runtime:, out:).call # => "/path/to/dist/Hello-ios"
    #--
    # SPDX-SnippetEnd
    #++
    class IOS < MobileProject
      # Fledge's framework, which the project compiles from the runtime's
      # folder of the same name, and whose module a host imports.
      FRAMEWORK = "FledgeRuby"

      # The build phase's script, which SPEC runs with /bin/sh.
      SCRIPT = "fledge-frameworks.sh"

      # Outfit's XCFramework, which holds Ruby.
      OUTFIT_FRAMEWORK = "OutfittedRuby.xcframework"

      # The slice of Outfit's XCFramework for devices, whose Ruby the app's
      # gems are checked against; the Simulator's has the same files.
      SLICE = "ios-arm64"

      # The asset catalog the template holds for an app with an icon.
      ASSETS = "Host/Assets.xcassets"

      # XcodeGen's spec of Fledge's part of the project, which the
      # template's <tt>project.yml</tt> includes, as a host's does.
      SPEC = "fledge-spec.yml"

      # Where the runtime's Ruby for devices is in its archive, for
      # Fledge::RuntimeContents.read.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   Fledge::MobileProject::IOS.ruby_under # => "OutfittedRuby.xcframework/ios-arm64/"
      #--
      # SPDX-SnippetEnd
      #++
      def self.ruby_under
        "#{OUTFIT_FRAMEWORK}/#{SLICE}/"
      end

      # Whether +path+ is a Mach-O file, not a link: one of Binary's
      # Mach-O magic numbers, and for a universal file's, which a Java
      # class file shares, a count of architectures below 45: a class
      # file has its minor and major versions there, and no major version
      # is below 45 (The Java Virtual Machine Specification, section 4.1).
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   Fledge::MobileProject::IOS.mach_o?("ext/aarch64-darwin/llhttp/api.o") # => true
      #--
      # SPDX-SnippetEnd
      #++
      def self.mach_o?(path)
        return false unless File.file?(path) && !File.symlink?(path)

        head = File.binread(path, 8).to_s
        return false unless Binary.format_of(head) == :macho

        !head.start_with?("\xCA\xFE\xBA\xBE".b) || head.byteslice(4, 4).to_s.unpack1("N").to_i.between?(1, 44)
      end

      private def system
        "ios"
      end

      private def template_files
        ["project.yml", SPEC]
      end

      private def included_files
        [SPEC, SCRIPT]
      end

      # The values for the marks of SPEC and <tt>project.yml</tt>, each in
      # JSON, which YAML reads as a quoted string, or for the linker's
      # flags as a list. RUBY_EMBED and EXTENSIONS are marks that only a
      # host's copy of an earlier template holds; they are filled so that
      # it is YAML #check_ruby_frameworks can read and refuse by name.
      private def tokens
        values = settings.to_h { |setting, value| [setting.to_s.upcase, JSON.generate(value)] }
        values.merge("RUBY_EMBED" => "true", "EXTENSIONS" => "")
      end

      # What the app's identity and libraries make of the settings that
      # differ from one app to the next, in SPEC and in IOSXcodeProject.
      private def settings
        version = MacBundle.bundle_version(@app.identity.version)
        {
          name: @app.name,
          identifier:,
          version:,
          build: @app.identity.build || version,
          app_icon: @app.identity.icon ? "AppIcon" : "",
          ldflags: ["$(inherited)", *main_thread_flags, *library_flags],
        }
      end

      # The linker's flags that link the libraries the app's host may call
      # (IOSLibraries#link_flags).
      private def library_flags
        @built ? libraries.link_flags : [] # : Array[String]
      end

      # The linker's flag that gives the main thread, where every app's
      # Ruby runs,
      # a 64 MB stack, as test/fixtures/sdl_phone's host asks for it.
      private def main_thread_flags
        ["-Wl,-stack_size,0x4000000"]
      end

      # Places the libraries the gems' builds made, which the build phase
      # makes frameworks of (IOSLibraries).
      private def place_extensions(project)
        libraries.place(project) if @built
      end

      # The libraries the app's gems built.
      private def libraries
        built = @built or raise Error, "the app has no extensions"
        @libraries ||= IOSLibraries.new(built)
      end

      private def write_entry(entry, root)
        entries.write(entry, root)
      end

      private def listed?(path)
        entries.link?(path)
      end

      # What goes into the Ruby root, its links listed and not written.
      private def entries
        @entries ||= IOSEntries.new
      end

      # Takes out of +root+ the file at each path where the build phase
      # links a library (IOSLibraries#links), and leaves out every other
      # Mach-O file the app's gems hold, saying which: iOS lets an app
      # carry compiled code only as its executable and in its frameworks
      # ("Placing content in a bundle", developer.apple.com), and a gem's
      # package may hold what its author built on a Mac, as llhttp-ffi
      # 0.5.1's holds the library and the object files its Rakefile made
      # there. Raises Fledge::Error for a path a link of the app's leads
      # to, which the build phase would write a link through, outside the
      # app's Ruby root for all it can tell.
      private def place_links(root)
        libraries.links.each do |path|
          refuse_linked_folders(root, path)
          entries.forget(path)
          FileUtils.rm_f(File.join(root, path))
        end
        found = Dir.glob("**/*", File::FNM_DOTMATCH, base: root).sort.select { |path| IOS.mach_o?(File.join(root, path)) }
        return if found.empty?

        found.each { |path| File.delete(File.join(root, path)) }
        @log&.puts "Left out of the iOS app, which carries compiled code only in its executable and its frameworks: #{found.join(', ')}"
      end

      # Raises Fledge::Error when a folder on the way to +path+ in +root+
      # is a link.
      private def refuse_linked_folders(root, path)
        folders = [] # : Array[String]
        Pathname(path).dirname.each_filename { |name| folders << [*folders.last, name].join("/") }
        linked = entries.linked_above(path) || folders.find { |folder| File.symlink?(File.join(root, folder)) }
        return unless linked

        raise Error, "#{path} is a library's path, and #{linked} on the way to it is a link: make it a folder"
      end

      # Moves the runtime's Ruby, Outfit's XCFramework, and Fledge's C into
      # +project+.
      private def place_runtime(tree, project)
        [FRAMEWORK, OUTFIT_FRAMEWORK].each { |folder| FileUtils.mv(File.join(tree, folder), project) }
        start_library_lists(project)
      end

      # Writes an empty list of the gems' libraries for each slice, which
      # IOSLibraries#place adds to, so that the build phase can tell a list
      # of none from a list that is missing, and fail for the latter.
      private def start_library_lists(project)
        Dir.glob("*/", base: File.join(project, OUTFIT_FRAMEWORK)).each do |slice|
          folder = File.join(project, IOSLibraries::FOLDER, slice)
          FileUtils.mkdir_p(folder)
          File.write(File.join(folder, IOSLibraries::LINKS), "")
        end
      end

      private def ruby_root(project)
        File.join(project, OUTFIT_FRAMEWORK, SLICE)
      end

      private def place_icons(project)
        icon = @app.identity.icon
        return remove_assets(project) unless icon

        place_icon(icon.png(Icon::IOS, "ios"), "#{ASSETS}/AppIcon.appiconset/AppIcon.png", project)
      end

      # Removes the icon's catalog of an app with none, or the link a host has
      # at its path, but nothing outside the project, where a host's link can
      # have its folder.
      private def remove_assets(project)
        FileUtils.rm_rf(File.join(project, ASSETS)) unless Entry.leads_out?(project, File.dirname(ASSETS))
      end

      # Writes the Xcode project: XcodeGen's, from a host's
      # <tt>project.yml</tt>, or else Fledge's, which leaves no
      # <tt>project.yml</tt> or SPEC that nothing reads.
      private def finish(project)
        [IOSEntries::LINKS, *IOSXcodeProject.files(@app.name)].each { |path| refuse_link(path, project) }
        entries.write_links(project)
        return IOSXcodeGen.new(project, app_name: @app.name, spec_name: shown("project.yml")).call if @host&.holds?("project.yml")

        FileUtils.rm([SPEC, "project.yml"].map { |file| File.join(project, file) })
        IOSXcodeProject.new(**settings).write(project)
      end
    end
  end
end
