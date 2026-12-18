# frozen_string_literal: true

require "fileutils"
require "json"
require "tmpdir"
require_relative "../command"
require_relative "../xcode"
require_relative "ios_framework_tools"

module Fledge
  class MobileProject
    # Packs dynamic libraries as the XCFrameworks an iOS app embeds: for
    # each library, a framework for each slice, its binary the library
    # with the install name <tt>@rpath/NAME.framework/NAME</tt>, and its
    # Info.plist, packed with <tt>xcodebuild -create-xcframework</tt> into
    # <tt>Frameworks/NAME.xcframework</tt>, which the project embeds.
    #
    # IOSLibraries packs a gem's libraries with it, IOSRubyExtensions the
    # runtime's extensions, and the iOS runtime's build Fledge's own
    # framework and the indexes of the runtime's extensions. That build
    # loads this file, and a runtime is built again whenever a file its
    # build loads changes (RuntimeBuilder::Key), so it loads none of the
    # code of a project's extension builds.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   framework = Fledge::MobileProject::IOSFrameworks::Framework.new("fledgeffi.thing",
    #     { "ios-arm64" => "build/device/libthing.dylib", "ios-arm64-simulator" => "build/simulator/libthing.dylib" }, {}, nil)
    #   Fledge::MobileProject::IOSFrameworks.xcframeworks("MyApp", [framework], identifier: "com.example.Hello", version: "1.0.0")
    #   # writes MyApp/Frameworks/fledgeffi.thing.xcframework
    #--
    # SPDX-SnippetEnd
    #++
    class IOSFrameworks
      # The folder of the project that holds the frameworks' XCFrameworks.
      FOLDER = "Frameworks"

      # The platform each slice's framework is for, as Info.plist's
      # CFBundleSupportedPlatforms names it.
      PLATFORMS = { "ios-arm64" => "iPhoneOS", "ios-arm64-simulator" => "iPhoneSimulator" }.freeze

      # What a link at +path+, relative to the Ruby root, which is the
      # app bundle's <tt>fledge/</tt> folder, holds to reach the binary of
      # the framework +name+ in the bundle's <tt>Frameworks/</tt>.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   Fledge::MobileProject::IOSFrameworks.target("app/ext/libthing.bundle", "fledgeffi.thing.ext.libthing.bundle")
      #   # => "../../../Frameworks/fledgeffi.thing.ext.libthing.bundle.framework/fledgeffi.thing.ext.libthing.bundle"
      #--
      # SPDX-SnippetEnd
      #++
      def self.target(path, name)
        "#{'../' * (path.count('/') + 1)}#{FOLDER}/#{name}.framework/#{name}"
      end

      # The Info.plist of the framework +name+ for the slice whose
      # platform is +platform+, in an app whose bundle identifier is
      # +identifier+ and bundle version +version+: the keys CPython's iOS
      # frameworks carry (<tt>Apple/testbed/Python.xcframework/build/
      # iOS-dylib-Info-template.plist</tt> at v3.14.0), with
      # <tt>FMWK</tt>, a framework's package type, and the app's own
      # minimum iOS.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   Fledge::MobileProject::IOSFrameworks.info("fledgeffi.thing.ext.libthing.so", identifier: "com.example.Hello",
      #     version: "1.0.0", platform: "iPhoneOS")["CFBundleIdentifier"]
      #   # => "com.example.Hello.fledgeffi.thing.ext.libthing.so"
      #--
      # SPDX-SnippetEnd
      #++
      def self.info(name, identifier:, version:, platform:)
        {
          "CFBundleDevelopmentRegion" => "en",
          "CFBundleExecutable" => name,
          "CFBundleIdentifier" => "#{identifier}.#{name}",
          "CFBundleInfoDictionaryVersion" => "6.0",
          "CFBundleName" => name,
          "CFBundlePackageType" => "FMWK",
          "CFBundleShortVersionString" => version,
          "CFBundleSupportedPlatforms" => [platform],
          "CFBundleVersion" => version,
          "MinimumOSVersion" => "15.0",
        }
      end

      # An XCFramework for IOSFrameworks.xcframeworks to write: the
      # framework's +name+; +slices+, the path of its dynamic library in
      # each slice; +manifests+, the path of the privacy manifest in each
      # slice that has one; and +index+, the Info.plist
      # <tt>xcodebuild -create-xcframework</tt> wrote for these slices of
      # this framework when the runtime was built, or +nil+.
      Framework = Data.define(:name, :slices, :manifests, :index)

      # Writes into +project+'s FOLDER the XCFramework of each of
      # +frameworks+ (Framework), whose binary for each slice is a copy of
      # the dynamic library at its path there, with the install name
      # <tt>@rpath/NAME.framework/NAME</tt> and the Info.plist #info gives
      # for an app whose bundle identifier is +identifier+ and bundle
      # version +version+, and for each slice in the manifests that privacy
      # manifest as its PrivacyInfo.xcprivacy.
      #
      # A framework with an +index+ has each slice's framework put at the
      # path that index names, and the index beside them, as
      # <tt>xcodebuild -create-xcframework</tt> copies them, so an app with
      # a hundred of Ruby's extensions does not start Xcode's build tool a
      # hundred times.
      #
      # The frameworks are written together, so that the tools that finish
      # them run once for all and not once for each, or several at a time
      # (IOSFrameworkTools). Raises Fledge::Error, naming the framework,
      # when a tool fails.
      def self.xcframeworks(project, frameworks, identifier:, version:)
        Dir.mktmpdir do |work|
          folders = frameworks.to_h { |framework| [framework, lay_out(project, work, framework, identifier:, version:)] }
          tools = IOSFrameworkTools.new
          tools.install_names(folders.flat_map { |framework, list| list.map { |folder| edit(framework.name, folder) } })
          tools.convert_plists(folders.values.flatten.map { |folder| File.join(folder, "Info.plist") })
          folders.each_key { |framework| copy_index(project, framework) }
          packed = folders.reject { |framework, _list| framework.index }
          tools.create_xcframeworks(packed.map { |framework, list| IOSFrameworkTools::Pack.new(framework.name, list, output(project, framework)) })
        end
      end

      # Writes the frameworks of +framework+, one for each slice, under
      # +work+ or, for a framework with an index, in its XCFramework in
      # +project+: a copy of the dynamic library as its binary, the
      # privacy manifest if there is one, and the Info.plist as JSON, which
      # IOSFrameworkTools#convert_plists makes XML. Returns their folders.
      private_class_method def self.lay_out(project, work, framework, identifier:, version:)
        framework.slices.map do |slice, path|
          folder = File.join(framework.index ? output(project, framework) : File.join(work, framework.name), slice, "#{framework.name}.framework")
          FileUtils.mkdir_p(folder)
          FileUtils.cp(path, File.join(folder, framework.name))
          manifest = framework.manifests[slice]
          FileUtils.cp(manifest, File.join(folder, "PrivacyInfo.xcprivacy")) if manifest
          File.write(File.join(folder, "Info.plist"),
            JSON.generate(info(framework.name, identifier:, version:, platform: PLATFORMS.fetch(slice))))
          folder
        end
      end

      # The edit that gives the binary of the framework +name+ in +folder+
      # its install name, <tt>@rpath/NAME.framework/NAME</tt>.
      private_class_method def self.edit(name, folder)
        IOSFrameworkTools::Edit.new(name, File.join(folder, name), "@rpath/#{name}.framework/#{name}")
      end

      # Puts +framework+'s index, if it has one, in its XCFramework in
      # +project+ as the XCFramework's Info.plist.
      private_class_method def self.copy_index(project, framework)
        index = framework.index or return
        FileUtils.cp(index, File.join(output(project, framework), "Info.plist"))
      end

      # The path of +framework+'s XCFramework in +project+.
      private_class_method def self.output(project, framework)
        File.join(project, FOLDER, "#{framework.name}.xcframework")
      end
    end
  end
end
