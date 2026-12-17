# frozen_string_literal: true

require "fileutils"
require_relative "../error"
require_relative "../mobile_extensions"
require_relative "ios_frameworks"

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
    # This class packs each library as an XCFramework (IOSFrameworks),
    # which the project embeds and does not link, and writes, in the Ruby
    # root, a relative link at each of the library's paths to
    # <tt>Frameworks/NAME.framework/NAME</tt> in the built app's bundle,
    # which dangles in the project and leads to the framework in the app.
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

      # Writes each framework's XCFramework into +project+'s
      # IOSFrameworks::FOLDER, and
      # returns their names.
      def call(project)
        IOSFrameworks.xcframeworks(project, frameworks.map { |name, slices| IOSFrameworks::Framework.new(name, slices.transform_values(&:path), {}, nil) },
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
            File.symlink(IOSFrameworks.target(path, name), at)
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
