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
require_relative "ios_ruby_extensions"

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
    # runtime's two XCFrameworks: Outfit's <tt>OutfittedRuby.xcframework</tt>,
    # whose slices each hold the Ruby they run, which the project's build
    # phase copies into the app's bundle with ROOT for the SDK it builds
    # for, and Fledge's <tt>FledgeRuby.xcframework</tt>, the embedding API
    # linked against it; the host app,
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
      # Fledge's XCFramework, which holds the embedding API.
      FRAMEWORK = "FledgeRuby.xcframework"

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
        [SPEC]
      end

      # The values for the marks of SPEC and <tt>project.yml</tt>, each in
      # JSON, which YAML reads as a quoted string, or for the linker's
      # flags as a list, but for the dependencies, a block of the file's own.
      private def tokens
        icon = @app.identity.icon ? "AppIcon" : ""
        version = MacBundle.bundle_version(@app.identity.version)
        strings = {
"NAME" => @app.name,
"IDENTIFIER" => identifier,
"VERSION" => version,
"BUILD" => @app.identity.build || version,
"APP_ICON" => icon,
"LDFLAGS" => ["$(inherited)", *main_thread_flags],
"RUBY_EMBED" => ruby_extensions.dynamic?,
}.transform_values { |value| JSON.generate(value) }
        frameworks = @ruby_frameworks || [] # : Array[String]
        frameworks += libraries.frameworks.keys if @built
        strings.merge("EXTENSIONS" => IOS.dependencies(frameworks:, linked: @built ? libraries.linked : []))
      end

      # The block of SPEC's dependencies that the mark
      # +EXTENSIONS+ stands for: each of +frameworks+, the
      # runtime's own extensions and the libraries for Ruby's ffi, embedded
      # and not linked, since Ruby or its ffi opens each by its path, as on
      # a desktop, where no program links it; but those of +frameworks+
      # that +linked+ names (default: none) are linked as well, since the
      # app's host may call them (IOSLibraries#linked).
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   Fledge::MobileProject::IOS.dependencies(frameworks: []) # => ""
      #--
      # SPDX-SnippetEnd
      #++
      def self.dependencies(frameworks:, linked: [])
        frameworks.map do |name|
          "- framework: #{IOSFrameworks::FOLDER}/#{name}.xcframework\n        embed: true#{"\n        link: false" unless linked.include?(name)}"
        end.join("\n      ")
      end

      # The linker's flag that gives the main thread, where every app's
      # Ruby runs,
      # a 64 MB stack, as test/fixtures/sdl_phone's host asks for it.
      private def main_thread_flags
        ["-Wl,-stack_size,0x4000000"]
      end

      # Places a framework of each library for Ruby's ffi that a gem's
      # Rakefile built, and of each extension built as a file
      # (IOSLibraries).
      private def place_extensions(project)
        libraries.call(project) if @built
      end

      # The frameworks of the libraries for Ruby's ffi that the app's
      # gems built.
      private def libraries
        built = @built or raise Error, "the app has no extensions"
        @libraries ||= IOSLibraries.new(built, identifier:, version: MacBundle.bundle_version(@app.identity.version))
      end

      # Puts a link at each path where a gem looks for a library for
      # Ruby's ffi, to its framework in the app (IOSLibraries#link), and
      # leaves out of +root+ every other Mach-O file the app's gems hold,
      # saying which: iOS lets an app carry compiled code only as its
      # executable and in its frameworks ("Placing content in a bundle",
      # developer.apple.com), and a gem's package may hold what its
      # author built on a Mac, as llhttp-ffi 0.5.1's holds the library
      # and the object files its Rakefile made there.
      private def place_links(root)
        libraries.link(root)
        found = Dir.glob("**/*", File::FNM_DOTMATCH, base: root).sort.select { |path| IOS.mach_o?(File.join(root, path)) }
        return if found.empty?

        found.each { |path| File.delete(File.join(root, path)) }
        @log&.puts "Left out of the iOS app, which carries compiled code only in its executable and its frameworks: #{found.join(', ')}"
      end

      # Moves the runtime's two XCFrameworks into +project+, with a framework
      # of each of Ruby's own extensions and a link at each one's path
      # (IOSRubyExtensions).
      private def place_runtime(tree, project)
        [FRAMEWORK, OUTFIT_FRAMEWORK].each { |framework| FileUtils.mv(File.join(tree, framework), project) }
        extensions = @ruby_extensions = IOSRubyExtensions.new(File.join(project, OUTFIT_FRAMEWORK),
          indexes: File.join(project, FRAMEWORK, IOSRubyExtensions::INDEXES))
        @ruby_frameworks = extensions.call(project, identifier:, version: MacBundle.bundle_version(@app.identity.version))
        extensions.link
      end

      private def ruby_extensions
        @ruby_extensions or raise Error, "the iOS runtime is not in the project yet"
      end

      # Raises Fledge::Error when a target of +project+'s <tt>project.yml</tt>
      # lists FRAMEWORK without OUTFIT_FRAMEWORK, which FledgeRuby links, or
      # links either without embedding it, as a host's copy of a template
      # from before the runtime's Ruby was a framework does
      # (<tt>embed: false</tt>): the app would stop as it starts, since
      # iOS's loader would find no OutfittedRuby or FledgeRuby in it.
      private def check_ruby_embedded(project)
        spec = load_spec(project, "project.yml")
        targets = spec.is_a?(Hash) ? spec["targets"] : nil
        listed = targets.is_a?(Hash) ? targets.values : [] # : Array[Object]
        listed.each { |target| check_target_embeds(target) }
      end

      private def check_target_embeds(target)
        listed = target.is_a?(Hash) ? Array(target["dependencies"]) : [] # : Array[Object]
        dependencies = listed.grep(Hash) # : Array[Hash[String, untyped]]
        frameworks = dependencies.group_by { |dependency| dependency["framework"] }
        return unless frameworks.key?(FRAMEWORK)

        unless frameworks.key?(OUTFIT_FRAMEWORK)
          raise Error, "project.yml links #{FRAMEWORK}, which links #{OUTFIT_FRAMEWORK}, without #{OUTFIT_FRAMEWORK} among the same target's " \
            "dependencies: add - framework: #{OUTFIT_FRAMEWORK} with embed: true"
        end

        [FRAMEWORK, OUTFIT_FRAMEWORK].each do |name|
          next if frameworks.fetch(name).all? { |dependency| dependency["embed"] == true }

          raise Error, "project.yml links #{name} without embedding it, and the runtime's Ruby is a framework the app must embed: " \
            "give its dependency embed: @@RUBY_EMBED@@, as Fledge's template does"
        end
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
        check_ruby_embedded(project) if ruby_extensions.dynamic?
        Command.run("xcodegen", "generate", "--quiet", "--spec", File.join(project, "project.yml"), "--project", project, install: INSTALL)
      end
    end
  end
end
