# frozen_string_literal: true

require "fileutils"
require "json"
require "yaml"
require_relative "../command"
require_relative "../icon"
require_relative "../binary"
require_relative "../mac_bundle"
require_relative "ios_host_spec"
require_relative "ios_libraries"

module Fledge
  class MobileProject
    # An app's Xcode project for iPhone and iPad, as Fledge::MobileProject
    # describes it.
    #
    # The project is XcodeGen's, as Tauri's iOS projects are: Fledge writes
    # XcodeGen's spec of its part of the project, SPEC, from its template,
    # with the app's name, identifier, version, and build number, and a
    # <tt>project.yml</tt> that includes it, and XcodeGen writes
    # <tt>NAME.xcodeproj</tt> from them, so Fledge writes no Xcode project
    # file of its own. A host's <tt>project.yml</tt> includes SPEC too,
    # and holds only what the host adds (IOSHostSpec). Beside it go the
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

      # How to get XcodeGen, for the message when it is missing.
      INSTALL = "Install XcodeGen, which writes the Xcode project: brew install xcodegen, or its release from " \
        "https://github.com/yonaskolb/XcodeGen/releases."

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
        icon = @app.identity.icon ? "AppIcon" : ""
        version = MacBundle.bundle_version(@app.identity.version)
        strings = {
"NAME" => @app.name,
"IDENTIFIER" => identifier,
"VERSION" => version,
"BUILD" => @app.identity.build || version,
"APP_ICON" => icon,
"LDFLAGS" => ["$(inherited)", *main_thread_flags, *library_flags],
"RUBY_EMBED" => true,
}.transform_values { |value| JSON.generate(value) }
        strings.merge("EXTENSIONS" => "")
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
        linked = folders.find { |folder| File.symlink?(File.join(root, folder)) }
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

      # Raises Fledge::Error when a target of +project+'s <tt>project.yml</tt>
      # lists <tt>FledgeRuby.xcframework</tt>, which the runtime does not
      # hold (#refuse_xcframework); or builds FRAMEWORK into an app without
      # embedding OUTFIT_FRAMEWORK, which FledgeRuby links: the app would
      # stop as it starts, since iOS's loader would find no OutfittedRuby
      # in it.
      private def check_ruby_frameworks(project)
        spec = load_spec(project, "project.yml")
        targets = spec.is_a?(Hash) ? spec["targets"] : nil
        listed = targets.is_a?(Hash) ? targets : {} # : Hash[untyped, untyped]
        nothing = {} # : Hash[String, untyped]
        included = IOSHostSpec.new(spec, fledge: nothing).includes?
        listed.each { |name, target| check_target_frameworks(name.to_s, target, included:) if target.is_a?(Hash) }
      end

      private def check_target_frameworks(name, target, included:)
        listed = Array(target["dependencies"]).grep(Hash) # : Array[Hash[String, untyped]]
        refuse_xcframework(name, included:) if listed.any? { |dependency| dependency["framework"] == "#{FRAMEWORK}.xcframework" }
        return unless target["type"] == "application" && listed.any? { |dependency| dependency["target"] == FRAMEWORK }

        outfit = listed.select { |dependency| dependency["framework"] == OUTFIT_FRAMEWORK }
        return if outfit.any? && outfit.all? { |dependency| dependency["embed"] == true }

        raise Error, "#{shown('project.yml')} builds #{FRAMEWORK}, which links #{OUTFIT_FRAMEWORK}, into an app that does not embed it: add " \
          "- framework: #{OUTFIT_FRAMEWORK} with embed: true to the app's target"
      end

      # Refuses the dependency of the target +name+ on FledgeRuby.xcframework,
      # which a host from before FledgeRuby was a target of the project
      # lists, with the line to write: a <tt>project.yml</tt> that includes
      # SPEC (+included+) names the target FRAMEWORK in its place, but for
      # the app's own target, which SPEC gives it already, and one that
      # doesn't is a copy of Fledge's template, whose build phase would
      # make no framework of any extension.
      private def refuse_xcframework(name, included:)
        old = "- framework: #{FRAMEWORK}.xcframework"
        start = "#{shown('project.yml')}: #{name} depends on #{FRAMEWORK}.xcframework, which the runtime does not hold."
        unless included
          raise Error, "#{start} This file is a copy of fledge's template: in its place, write a project.yml with " \
            "include: [#{SPEC}] and only what your host adds"
        end

        raise Error, "#{start} Take the line #{old} out: #{SPEC} gives #{name} #{FRAMEWORK} already" if name == @app.name

        raise Error, "#{start} In place of the line #{old}, write - target: #{FRAMEWORK}"
      end

      private def ruby_root(project)
        File.join(project, OUTFIT_FRAMEWORK, SLICE)
      end

      private def place_icons(project)
        icon = @app.identity.icon
        return FileUtils.rm_rf(File.join(project, ASSETS)) unless icon

        place_icon(icon.png(Icon::IOS, "ios"), "#{ASSETS}/AppIcon.appiconset/AppIcon.png", project)
      end

      # Raises Fledge::Error when +project+'s <tt>project.yml</tt>
      # includes SPEC and gives a list or mapping of SPEC's as another
      # kind of value, or with <tt>:REPLACE</tt>, which XcodeGen would
      # take in place of Fledge's (IOSHostSpec).
      private def check_host_spec(project)
        spec = IOSHostSpec.new(load_spec(project, "project.yml"), fledge: load_spec(project, SPEC))
        replaced = spec.replaced
        return if replaced.empty?

        raise Error, "#{shown('project.yml')} gives #{replaced.join(', ')} in place of #{SPEC}'s, and XcodeGen would leave out fledge's " \
          "values: give a list where #{SPEC} has a list, and a mapping where it has a mapping, without :REPLACE, so that " \
          "XcodeGen adds yours to fledge's"
      end

      # The spec at +path+ in +project+, as YAML reads it, anchors and
      # aliases included, which XcodeGen reads too; or +nil+ for a file
      # that isn't YAML or isn't a file, as a host's folder, or link to
      # nothing, at +path+ isn't, which XcodeGen then refuses with its own
      # message.
      private def load_spec(project, path)
        YAML.safe_load_file(File.join(project, path), aliases: true)
      rescue Psych::SyntaxError, SystemCallError
        nil
      end

      # Has XcodeGen write the Xcode project from <tt>project.yml</tt>.
      private def finish(project)
        check_host_spec(project)
        check_ruby_frameworks(project)
        Command.run("xcodegen", "generate", "--quiet", "--spec", File.join(project, "project.yml"), "--project", project, install: INSTALL)
      end
    end
  end
end
