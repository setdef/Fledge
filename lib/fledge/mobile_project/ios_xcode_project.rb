# frozen_string_literal: true

require "fileutils"
require "json"

module Fledge
  class MobileProject
    # The Xcode project of an iOS app whose host has no
    # <tt>project.yml</tt>: <tt>NAME.xcodeproj</tt>, with the scheme NAME
    # that <tt>xcodebuild -scheme</tt> and Xcode's Run take, filled from
    # the templates in <tt>templates/ios_xcodeproj</tt>, so that writing
    # an iOS project needs Ruby alone, on any computer.
    #
    # Only the app's identity and the linker's flags differ from one app
    # to the next. Xcode takes in Host/ and FledgeRuby/ as synchronized
    # folders, so a file a host adds under Host/ is compiled or copied
    # without being listed. A host that needs targets, files elsewhere,
    # or settings of its own has a <tt>project.yml</tt>, which
    # MobileProject::IOSXcodeGen builds.
    #
    # The templates are XcodeGen's output for Fledge's IOS::SPEC, the
    # synchronized folders in place of its lists of files, so the two ways
    # build the same app, and change together.
    #
    # Use it from MobileProject::IOS.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   xcode = Fledge::MobileProject::IOSXcodeProject.new(
    #     name: "Hello", identifier: "com.example.Hello", version: "1.0.0", build: "1.0.0", app_icon: "", ldflags: ["$(inherited)"]
    #   )
    #   xcode.write("dist/Hello-ios") # writes dist/Hello-ios/Hello.xcodeproj
    #--
    # SPDX-SnippetEnd
    #++
    class IOSXcodeProject
      # The folder of the templates, apart from the folder of the project's
      # template, which is copied whole.
      TEMPLATES = File.join(MobileProject::TEMPLATES, "ios_xcodeproj")

      # [name] The app's name, which names the project, the app's target,
      #        and its scheme.
      # [identifier] The app's bundle identifier.
      # [version] MARKETING_VERSION.
      # [build] CURRENT_PROJECT_VERSION.
      # [app_icon] The name of the app's icon in its asset catalog, or an
      #            empty String for none.
      # [ldflags] The linker's flags of the app's target.
      def initialize(name:, identifier:, version:, build:, app_icon:, ldflags:)
        @name = name
        @identifier = identifier
        @version = version
        @build = build
        @app_icon = app_icon
        @ldflags = ldflags
      end

      # The files of the project of the app +name+, which each writer of one
      # writes: its settings, and the scheme that builds it.
      def self.files(name)
        ["#{name}.xcodeproj/project.pbxproj", "#{name}.xcodeproj/xcshareddata/xcschemes/#{name}.xcscheme"]
      end

      # Writes NAME.xcodeproj into the folder +project+.
      def write(project)
        settings, scheme = IOSXcodeProject.files(@name).map { |path| File.join(project, path) }
        FileUtils.mkdir_p(File.dirname(scheme.to_s))
        fill("project.pbxproj", settings.to_s, project_values)
        fill("app.xcscheme", scheme.to_s, "NAME" => attribute(@name))
      end

      # The values of the project file's marks, each as the file writes it:
      # a quoted string, whose escapes are JSON's for what a name, an
      # identifier, and a flag can hold, or a list in parentheses.
      private def project_values
        {
          "NAME" => quoted(@name),
          "PRODUCT" => quoted("#{@name}.app"),
          "IDENTIFIER" => quoted(@identifier),
          "VERSION" => quoted(@version),
          "BUILD" => quoted(@build),
          "APP_ICON" => quoted(@app_icon),
          "LDFLAGS" => "(#{@ldflags.map { |flag| "\n\t\t\t\t\t#{quoted(flag)}," }.join}\n\t\t\t\t)",
        }
      end

      # +value+ as the scheme, which is XML, writes it in an attribute,
      # without the quotes around it.
      private def attribute(value)
        value.encode(xml: :attr).delete_prefix('"').delete_suffix('"')
      end

      private def quoted(value)
        JSON.generate(value)
      end

      private def fill(template, path, values)
        File.binwrite(path, MobileProject.filled(File.read(File.join(TEMPLATES, template), mode: "rb", encoding: Encoding::UTF_8), values))
      end
    end
  end
end
