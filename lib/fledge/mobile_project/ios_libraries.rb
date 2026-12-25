# frozen_string_literal: true

require "fileutils"
require_relative "../entry"
require_relative "../error"
require_relative "../mobile_extensions"

module Fledge
  class MobileProject
    # Puts the libraries an iOS app's Ruby opens by path into the Xcode
    # project, for the build phase (IOS::SCRIPT) to make a framework of
    # each, and a link at each path where the gem's Ruby looks for it.
    #
    # A gem's extension built as a file (MobileExtensions::Library) is
    # one, which Ruby's dln opens from where a desktop has its file, as it
    # opens the runtime's extensions; and a gem's Rakefile may build a
    # library for Ruby's ffi to open by its path in the gem
    # (MobileExtensions::FfiLibrary). iOS takes a third-party dynamic
    # library only inside a framework, in the app's <tt>Frameworks</tt>
    # folder ("Placing content in a bundle", developer.apple.com), and
    # Apple's way to serve code that loads a library by a path where no
    # code may sit is a symbolic link there to where the code is
    # ("Embedding nonstandard code structures in a bundle",
    # developer.apple.com, "Use symlinks for gnarly edge cases").
    #
    # This class writes each slice's libraries to FOLDER/SLICE, each file
    # named for its framework, with their list, LINKS, in the form of
    # Outfit's <tt>outfit.links</tt>: a line for each of a library's paths,
    # its framework's name, a tab, and the path, and one with no path for a
    # library that no link leads to.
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
    #   libraries = Fledge::MobileProject::IOSLibraries.new(built)
    #   libraries.place(project)
    #   libraries.links # => ["lib/ruby/gems/4.1.0+5/gems/llhttp-ffi-0.5.1/ext/aarch64-darwin/libllhttp-ext.bundle"]
    #--
    # SPDX-SnippetEnd
    #++
    class IOSLibraries
      # The project's folder of the libraries, a folder for each slice.
      FOLDER = "Libraries"

      # The list in each slice's folder of the libraries and their paths.
      LINKS = "fledge.links"

      # What begins the name of a library for ffi's framework:
      # <tt>fledgeffi.GEM.PATH</tt>.
      PREFIX = "fledgeffi"

      # What begins the name of a gem's extension's framework:
      # <tt>fledgeext.FEATURE.EXT</tt>, as the runtime's own begin with
      # <tt>outfittedrubyext</tt>. A feature names one extension in the app
      # whichever gem has it, since <tt>require</tt> finds one file for it.
      EXTENSION = "fledgeext"

      # The name of +library+'s framework: for an extension, EXTENSION and
      # its file; for a library for ffi, PREFIX, its gem's name, and its
      # path in the gem; with the slashes as dots, each character
      # MobileExtensions::ForeignLibrary::UNSAFE a hyphen; for a static library from outside the gems, the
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
        return MobileExtensions::ForeignLibrary.name_for(library.file) if library.is_a?(MobileExtensions::ForeignLibrary)

        start = library.is_a?(MobileExtensions::Library) ? EXTENSION : "#{PREFIX}.#{library.gem}"
        "#{start}.#{library.file.tr('/', '.')}".gsub(MobileExtensions::ForeignLibrary::UNSAFE, "-")
      end

      # [built] The MobileExtensions::Built whose libraries the app
      #         carries.
      def initialize(built)
        @built = built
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

      # The paths, relative to the app's Ruby root, where the build phase
      # links a library.
      def links
        frameworks.values.flat_map { |slices| slices.values.first&.links || [] }
      end

      # The linker's flags that link, into the app, the static libraries
      # from outside the gems, whose functions an app's host may call
      # (MobileExtensions::ForeignLibrary): each slice's library, whose
      # install name is its framework's, so that the app loads the
      # framework the build phase makes of it. FLEDGE_SLICE is SPEC's
      # setting of the slice.
      def link_flags
        @built.targets.values.first&.foreign_libraries.to_a
          .map { |library| "\"$(PROJECT_DIR)/#{FOLDER}/$(FLEDGE_SLICE)/#{IOSLibraries.framework_name(library)}\"" }
      end

      # Writes each slice's libraries and their list into +project+. Raises
      # Fledge::Error for a path that the list can't hold.
      def place(project)
        frameworks.each do |name, slices|
          slices.each do |slice, library|
            folder = File.join(project, FOLDER, slice)
            FileUtils.mkdir_p(folder)
            FileUtils.cp(library.path, File.join(folder, name))
            File.write(File.join(folder, LINKS), lines(name, library), mode: "ab")
          end
        end
      end

      # The lines of LINKS for +library+, whose framework is +name+. A gem
      # names its libraries, so each path is checked: a tab or a line break
      # would end it early for the build phase, and an Entry's refusals
      # keep it inside the app's Ruby root.
      private def lines(name, library)
        paths = library.links
        paths.each do |path|
          raise Error, "#{library.gem}'s #{path.inspect} holds a tab or a line break, which no path of an iOS app may" if path.match?(/[\t\r\n]/)

          Entry.file(path, "")
        end
        (paths.empty? ? [""] : paths).map { |path| "#{name}\t#{path}\n" }.join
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
