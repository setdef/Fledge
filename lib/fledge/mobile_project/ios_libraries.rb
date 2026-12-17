# frozen_string_literal: true

require "fileutils"
require "json"
require "tmpdir"
require_relative "../binary"
require_relative "../command"
require_relative "../error"
require_relative "../mobile_extensions"
require_relative "../xcode"
require_relative "ios_framework_tools"

module Fledge
  class MobileProject
    # Puts the libraries an iOS app's Ruby opens by path into the Xcode
    # project, each in a framework of its own, and a link at each path
    # where the gem's Ruby looks for it.
    #
    # A gem's extension built as a file (MobileExtensions::Library) is
    # one, which Ruby's dln opens from where a desktop has its file, as it
    # opens the runtime's extensions (IOSRubyExtensions); and a gem's
    # Rakefile may build a library for Ruby's ffi to open by its
    # path in the gem (MobileExtensions::FfiLibrary). iOS takes a
    # third-party dynamic library only inside a framework, in the app's
    # <tt>Frameworks</tt> folder ("Placing content in a bundle",
    # developer.apple.com), and Apple's way to serve code that loads a
    # library by a path where no code may sit is a symbolic link there to
    # where the code is ("Embedding nonstandard code structures in a
    # bundle", developer.apple.com, "Use symlinks for gnarly edge
    # cases").
    #
    # This class makes, for each library, a framework for each slice,
    # its binary the library with the install name
    # <tt>@rpath/NAME.framework/NAME</tt>, and its Info.plist, and packs
    # the two with <tt>xcodebuild -create-xcframework</tt> into
    # <tt>Frameworks/NAME.xcframework</tt>, which the project embeds and
    # does not link; and it writes, in the Ruby root, a relative link at
    # each of the library's paths to <tt>Frameworks/NAME.framework/NAME</tt>
    # in the built app's bundle, which dangles in the project and leads to
    # the framework in the app.
    #
    # Use it from MobileProject::IOS, once the extensions are built.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   libraries = Fledge::MobileProject::IOSLibraries.new(built, identifier: "com.example.Hello", version: "1.0.0")
    #   libraries.call(project) # => ["fledgeffi.llhttp-ffi.ext.aarch64-darwin.libllhttp-ext.bundle"]
    #   libraries.link(File.join(project, "fledge"))
    #--
    # SPDX-SnippetEnd
    #++
    class IOSLibraries
      # The folder of the project that holds the frameworks' XCFrameworks.
      FOLDER = "Frameworks"

      # What begins the name of a library for ffi's framework:
      # <tt>fledgeffi.GEM.PATH</tt>.
      PREFIX = "fledgeffi"

      # What begins the name of a gem's extension's framework:
      # <tt>fledgeext.FEATURE.EXT</tt>, as the runtime's own begin with
      # <tt>outfittedrubyext</tt>. A feature names one extension in the app
      # whichever gem has it, since <tt>require</tt> finds one file for it.
      EXTENSION = "fledgeext"

      # The characters a framework's name may not hold, since it ends its
      # CFBundleIdentifier, which takes only letters, digits, hyphens, and
      # periods (CFBundleIdentifier, developer.apple.com).
      UNSAFE = /[^A-Za-z0-9.-]/

      # The platform each slice's framework is for, as Info.plist's
      # CFBundleSupportedPlatforms names it.
      PLATFORMS = { "ios-arm64" => "iPhoneOS", "ios-arm64-simulator" => "iPhoneSimulator" }.freeze

      # The name of +library+'s framework: for an extension, EXTENSION and
      # its file; for a library for ffi, PREFIX, its gem's name, and its
      # path in the gem; with the slashes as dots, each character outside
      # UNSAFE a hyphen; for a static library from outside the gems, the
      # name MobileExtensions::ForeignLibrary.name_for gives it.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   Fledge::MobileProject::IOSLibraries.framework_name(library) # => "fledgeffi.scrypt.ext.scrypt.aarch64-darwin.libscrypt-ext.bundle"
      #--
      # SPDX-SnippetEnd
      #++
      def self.framework_name(library)
        return MobileExtensions::ForeignLibrary.name_for(library.file).gsub(UNSAFE, "-") if library.is_a?(MobileExtensions::ForeignLibrary)

        start = library.is_a?(MobileExtensions::Library) ? EXTENSION : "#{PREFIX}.#{library.gem}"
        "#{start}.#{library.file.tr('/', '.')}".gsub(UNSAFE, "-")
      end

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
      #   Fledge::MobileProject::IOSLibraries.target("app/ext/libthing.bundle", "fledgeffi.thing.ext.libthing.bundle")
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
      #   Fledge::MobileProject::IOSLibraries.info("fledgeffi.thing.ext.libthing.so", identifier: "com.example.Hello",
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

      # An XCFramework for IOSLibraries.xcframeworks to write: the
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
      # them run once for all and not once for each (IOSFrameworkTools).
      # Raises Fledge::Error, naming the framework, when a tool fails.
      def self.xcframeworks(project, frameworks, identifier:, version:)
        Dir.mktmpdir("fledge-framework") do |work|
          folders = frameworks.to_h { |framework| [framework, lay_out(project, work, framework, identifier:, version:)] }
          tools = IOSFrameworkTools.new
          tools.install_names(folders.flat_map { |framework, list| list.map { |folder| edit(framework.name, folder) } })
          tools.convert_plists(folders.values.flatten.map { |folder| File.join(folder, "Info.plist") })
          folders.each { |framework, list| pack(project, framework, list) }
        end
      end

      # Writes the frameworks of +framework+, one for each slice, under
      # +work+ or, for a framework with an index, in its XCFramework in
      # +project+: a copy of the dynamic library as its binary, the
      # privacy manifest if there is one, and the Info.plist as JSON, which
      # IOSFrameworkTools#convert_plists makes XML. Returns their folders.
      private_class_method def self.lay_out(project, work, framework, identifier:, version:)
        output = File.join(project, FOLDER, "#{framework.name}.xcframework")
        framework.slices.map do |slice, path|
          folder = File.join(framework.index ? output : File.join(work, framework.name), slice, "#{framework.name}.framework")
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

      # Makes the XCFramework of +framework+ in +project+ of its +folders+
      # that are written, with <tt>xcodebuild -create-xcframework</tt>, or
      # from its index.
      private_class_method def self.pack(project, framework, folders)
        output = File.join(project, FOLDER, "#{framework.name}.xcframework")
        return FileUtils.cp(framework.index, File.join(output, "Info.plist")) if framework.index

        Command.run("xcodebuild", "-create-xcframework", *folders.flat_map { |folder| ["-framework", folder] }, "-output", output,
          install: Xcode::INSTALL)
      end

      # [built] The MobileExtensions::Built whose libraries the app
      #         carries.
      # [identifier] The app's bundle identifier.
      # [version] The app's bundle version.
      def initialize(built, identifier:, version:)
        @built = built
        @identifier = identifier
        @version = version
      end

      # Each library's framework by its name, with the library for each
      # slice: the extensions built as files and the libraries for ffi.
      # Raises Fledge::Error for two libraries whose frameworks
      # would have one name, or slices that built different libraries.
      def frameworks
        @frameworks ||= begin
          slices = @built.targets.transform_values { |build| named([*build.libraries, *build.ffi_libraries, *build.foreign_libraries]) }
          files = slices.values.map { |named| named.transform_values(&:file) }.uniq
          raise Error, "the app's gems built different libraries for each iOS slice: #{files.map { |named| named.values.sort }.join(' and ')}" if
            files.size > 1

          (files.first || {}).keys.to_h { |name| [name, slices.transform_values { |named| named.fetch(name) }] }
        end
      end

      # The names of the frameworks the app links, as well as embeds: those
      # of the static libraries from outside the gems, whose functions an
      # app's host may call (MobileExtensions::ForeignLibrary).
      def linked
        @built.targets.values.first&.foreign_libraries.to_a.map { |library| IOSLibraries.framework_name(library) }
      end

      # Writes each framework's XCFramework into +project+'s FOLDER, and
      # returns their names.
      def call(project)
        IOSLibraries.xcframeworks(project, frameworks.map { |name, slices| Framework.new(name, slices.transform_values(&:path), {}, nil) },
          identifier: @identifier, version: @version)
        frameworks.keys
      end

      # Writes in +ruby_root+ a link at each path of each library to its
      # framework's binary in the app, in place of any file there.
      def link(ruby_root)
        frameworks.each do |name, slices|
          slices.values.first&.links&.each do |path|
            at = File.join(ruby_root, path)
            FileUtils.mkdir_p(File.dirname(at))
            FileUtils.rm_f(at)
            File.symlink(IOSLibraries.target(path, name), at)
          end
        end
      end

      # +libraries+, one slice's, by their frameworks' names, refusing two
      # with one name.
      private def named(libraries)
        named = {} # : Hash[String, library]
        libraries.each do |library|
          name = IOSLibraries.framework_name(library)
          if (other = named[name])
            raise Error, "#{other.gem}'s #{other.file} and #{library.gem}'s #{library.file} would both be the framework #{name} " \
              "in the iOS app"
          end

          named[name] = library
        end
        named
      end
    end
  end
end
