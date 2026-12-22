# frozen_string_literal: true

require "fileutils"
require_relative "../error"
require_relative "android_libraries"
require_relative "android_linkage"
require_relative "android_packaging"
require_relative "../platform"
require_relative "../icon"
require_relative "../mac_bundle"

module Fledge
  class MobileProject
    # An app's Gradle project for Android, as Fledge::MobileProject
    # describes it.
    #
    # The project is one Android app module, with Gradle's own wrapper,
    # pinned to the Gradle Fledge's runtime is built with, as Briefcase's,
    # Tauri's, and React Native's Android projects carry one, so
    # <tt>./gradlew assembleDebug</tt> builds it with nothing but a JDK
    # and the Android SDK, and Android Studio opens it. The module's
    # <tt>build.gradle</tt> applies the Android Gradle plugin and then
    # SCRIPT, Fledge's part of the build, as a host's
    # <tt>build.gradle</tt> does too, holding only what the host adds. The runtime's
    # <tt>FledgeRuby.aar</tt> is in <tt>libs/</tt>; its <tt>lib/</tt>,
    # <tt>libexec/</tt>, and Ruby's headers in <tt>include/</tt>, which
    # mkmf looks for as on a desktop, are in ROOT, which the build stores as the asset
    # <tt>fledge.zip</tt> that <tt>org.setdef.fledge.FledgeRuby</tt>
    # unpacks. The
    # app's identifier is its <tt>applicationId</tt>, its name its
    # label, its version its
    # <tt>versionName</tt> and, as a number, its <tt>versionCode</tt>
    # (.version_code), which the build number gives when the project
    # has one; and when <tt>fledge.kdl</tt> names an icon,
    # <tt>ICON-48.png</tt> to <tt>ICON-192.png</tt> are its launcher icon
    # in each density's <tt>mipmap-</tt> folder.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::MobileProject::Android.new(app:, runtime:, out:).call # => "/path/to/dist/Hello-android"
    #--
    # SPDX-SnippetEnd
    #++
    class Android < MobileProject
      # The Android Gradle plugin's version, the one Fledge's runtime is
      # built and checked with (<tt>runtime/sources.yml</tt>).
      AGP = "9.4.1"

      # An identifier Android takes as an <tt>applicationId</tt>: two or
      # more parts between dots, each a letter and then letters, digits,
      # and underscores.
      APPLICATION_ID = /\A[A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z][A-Za-z0-9_]*)+\z/

      # The largest <tt>versionCode</tt> Google Play takes.
      VERSION_CODE_MAX = 2_100_000_000

      # The runtime's files the project takes: Fledge's library and
      # Outfit's, in +libs+, and Ruby, in ROOT.
      AARS = %w[FledgeRuby.aar OutfittedRuby.aar].freeze

      # The file of the runtime that lists where Ruby's own native
      # libraries answer to, as Outfit's release has it, which the
      # project keeps in ROOT as AndroidLibraries::LINKS.
      OUTFIT_LINKS = "outfit.links"

      # Fledge's part of the app module's build, which the template's
      # <tt>build.gradle</tt> applies, as a host's does.
      SCRIPT = AndroidPackaging::SCRIPT

      # What begins the name of each of Ruby's own extensions among the
      # native libraries of Outfit's AAR: <tt>liboutfittedrubyext.PATH.so</tt>.
      RUNTIME_EXTENSION = "liboutfittedrubyext"

      # The <tt>versionCode</tt> for +build+, the project's build number,
      # when it has one: a build of one number is the code as it is, and
      # of two or three numbers it is made as a version's is, each of the
      # first three numbers in three digits, so that "1.2.417" is 1002417.
      # Otherwise the code is made from +version+: each of its first three
      # numbers in three digits, as Briefcase pads a version's parts into
      # one, so that each later version has a greater code, and 1 for
      # 0.0.0, since Android takes no code below 1. Raises Fledge::Error
      # for a build that is no code Android takes, and for a version whose
      # second or third number is above 999, or whose code would be above
      # VERSION_CODE_MAX.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   Fledge::MobileProject::Android.version_code("1.2.3")                    # => 1002003
      #   Fledge::MobileProject::Android.version_code("0.1.0.pre.1")              # => 1000
      #   Fledge::MobileProject::Android.version_code("0.0.0")                    # => 1
      #   Fledge::MobileProject::Android.version_code("1.2.3", build: "417")      # => 417
      #   Fledge::MobileProject::Android.version_code("1.2.3", build: "1.2.417")  # => 1002417
      #--
      # SPDX-SnippetEnd
      #++
      def self.version_code(version, build: nil)
        return build_code(build) if build

        major, minor, patch = MacBundle.bundle_version(version).split(".").map(&:to_i)
        code = (major.to_i * 1_000_000) + (minor.to_i * 1000) + patch.to_i
        if minor.to_i > 999 || patch.to_i > 999 || code > VERSION_CODE_MAX
          raise Error, "Android needs a whole-number versionCode no greater than #{VERSION_CODE_MAX}, which Fledge makes from " \
            "the version's numbers, three digits each, and #{version} does not fit"
        end

        [code, 1].max
      end

      # The code for +build+, which is one to three whole numbers
      # between periods (Config::Build).
      private_class_method def self.build_code(build) # :nodoc:
        major, minor, patch = numbers = build.split(".").map(&:to_i)
        code = numbers.one? ? major.to_i : (major.to_i * 1_000_000) + (minor.to_i * 1000) + patch.to_i
        return code if code.between?(1, VERSION_CODE_MAX) && numbers.drop(1).all? { |number| number <= 999 }

        reason = if numbers.one?
          "a build of one number is the code as it is, and Android takes a whole number from 1 to #{VERSION_CODE_MAX}"
        else
          "Fledge makes the code of a build of two or three numbers from the major times 1,000,000, plus the minor times 1,000, " \
            "plus the patch, so the minor and the patch are at most 999 and the code is from 1 to #{VERSION_CODE_MAX}"
        end
        raise Error, "fledge.kdl's build #{build.inspect} is no versionCode Android takes: #{reason}"
      end

      # Where the runtime's Ruby is in its archive, for
      # Fledge::RuntimeContents.read: at its top, one tree for both ABIs.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   Fledge::MobileProject::Android.ruby_under # => ""
      #--
      # SPDX-SnippetEnd
      #++
      def self.ruby_under
        ""
      end

      private def system
        "android"
      end

      private def template_files
        %W[
          settings.gradle
          build.gradle
          #{SCRIPT}
          src/main/AndroidManifest.xml
          src/main/res/values/strings.xml
          src/main/java/org/setdef/fledge/host/MainActivity.java
]
      end

      private def included_files
        [SCRIPT]
      end

      # The values for the templates' marks, each written as the file that
      # holds it reads it: Groovy's single-quoted strings in the Gradle
      # files, and an Android string resource in XML for the name.
      # LOAD_EXTENSIONS is empty: nothing is loaded by name, and the mark
      # stays for a host's copy that holds it.
      private def tokens
        version = @app.identity.version
        {
          "AGP" => AGP,
          "PROJECT_NAME" => groovy(@app.name),
          "APPLICATION_ID" => application_id,
          "VERSION_CODE" => Android.version_code(version, build: @app.identity.build).to_s,
          "VERSION_NAME" => groovy(version),
          "NAME" => string_resource(@app.name),
          "ICON" => @app.identity.icon ? ' android:icon="@mipmap/ic_launcher"' : "",
          "LOAD_EXTENSIONS" => "",
        }
      end

      private def application_id
        id = identifier
        return id if id.match?(APPLICATION_ID)

        raise Error, "#{File.join(@app.root, Config::FILE)}: Android takes #{id} for no applicationId: each part between its dots " \
          "must begin with a letter and hold only letters, digits, and underscores, such as #{id.tr('-', '_').gsub(/\.(?=\d)/, '.a')}"
      end

      private def groovy(text)
        text.gsub("\\") { "\\\\" }.gsub("'") { "\\'" }
      end

      # +text+ as an Android string resource reads it: its backslashes and
      # quotation marks escaped, a leading <tt>@</tt> or <tt>?</tt> too,
      # and XML's own characters as entities.
      private def string_resource(text)
        escaped = text.gsub(/[\\'"]/) { |character| "\\#{character}" }
        escaped = "\\#{escaped}" if escaped.start_with?("@", "?")
        escaped.gsub("&", "&amp;").gsub("<", "&lt;").gsub(">", "&gt;")
      end

      # Moves the runtime's AARs into +libs+ and its Ruby into ROOT, with
      # the runtime's OUTFIT_LINKS as AndroidLibraries::LINKS, which lists,
      # for each ABI, each of Ruby's own extensions in Outfit's AAR and its
      # path in ROOT, and which the app's own lines join
      # (#runtime_extensions?).
      private def place_runtime(tree, project)
        root = File.join(project, ROOT)
        FileUtils.mkdir_p([root, File.join(project, "libs")])
        %w[lib libexec bin].each { |folder| FileUtils.mv(File.join(tree, folder), root) if File.directory?(File.join(tree, folder)) }
        links = File.join(tree, OUTFIT_LINKS)
        FileUtils.mv(links, File.join(root, AndroidLibraries::LINKS)) if File.file?(links)
        FileUtils.mkdir_p(File.join(root, "include"))
        Dir.glob(File.join(tree, "include", "ruby-*")).each { |headers| FileUtils.mv(headers, File.join(root, "include")) }
        AARS.each { |aar| FileUtils.mv(File.join(tree, aar), File.join(project, "libs")) }
      end

      # Where ROOT keeps RubyGems' wrapper of each gem's command, which
      # the app's Ruby reads in place of <tt>bin/NAME</tt>
      # (runtime/mobile/android.c, FLEDGE_COMMANDS).
      COMMANDS = "libexec/commands"

      # The runtime's ruby program, as the package installer extracts it
      # into the app's native library folder.
      PROGRAM = "libfledgerubyexe.so"

      # Moves each gem's command in ROOT's <tt>bin/</tt>, the runtime's
      # and the app's gems', RubyGems' wrapper as a desktop has it, into
      # COMMANDS, and adds the lines of AndroidLibraries::LINKS that make
      # <tt>bin/NAME</tt> a link to PROGRAM for each ABI as the app
      # starts. Android lets an app run only what its package installer
      # extracts, its native libraries, so the wrapper in the app's files
      # can be read but not run; the program run as NAME runs Ruby on
      # the wrapper, and Ruby reads the wrapper wherever it reads
      # <tt>bin/NAME</tt>.
      private def place_commands(root)
        bin = File.join(root, "bin")
        return unless File.directory?(bin)

        names = Dir.children(bin).sort
        FileUtils.mkdir_p(File.join(root, COMMANDS))
        names.each { |name| FileUtils.mv(File.join(bin, name), File.join(root, COMMANDS, name)) }
        FileUtils.rmdir(bin)
        lines = MobileExtensions::Targets::ANDROID_ABIS.values.sort.flat_map { |abi| names.map { |name| "#{abi}\t#{PROGRAM}\tbin/#{name}\n" } }
        File.write(File.join(root, AndroidLibraries::LINKS), lines.join, mode: "a")
      end

      # The folder in ROOT that holds, under each ABI's name, what that
      # ABI's build of a gem left for itself, at its path in ROOT.
      ABI_FILES = ".fledge-abi"

      # The file in ROOT that lists each file in ABI_FILES, a line each:
      # the ABI and the path, separated by a tab.
      FILES = "fledge.files"

      # Puts what each ABI's build of a gem left for itself
      # (MobileExtensions::Built#apart) in ABI_FILES, and lists it in
      # FILES, from which the runtime moves the app's own ABI's copy to
      # its path as the app starts (runtime/mobile/library_links.c,
      # fledge_place_abi_files), since one <tt>fledge.zip</tt> serves
      # every ABI and Android packs no asset for one ABI alone.
      private def place_apart(root)
        built = @built or return
        lines = built.apart.sort.flat_map do |name, entries|
          abi = built.targets.fetch(name).target.abi.to_s
          entries.map do |entry|
            entry.with(path: "#{ABI_FILES}/#{abi}/#{entry.path}").write_into(root)
            "#{abi}\t#{entry.path}\n"
          end
        end
        File.write(File.join(root, FILES), lines.join) unless lines.empty?
      end

      # An extension built as a file (MobileExtensions::Library) and a
      # library a Rakefile built for Ruby's ffi
      # (MobileExtensions::FfiLibrary) each go to <tt>jniLibs/</tt> on
      # their own, linked from where a desktop has the file as the app
      # starts (AndroidLibraries). Once all of them are in place, the
      # NDK's shared C++ runtime goes beside them where one of them needs
      # it, as every one with C++ does (AndroidLibraries#carry_cxx_runtime).
      private def place_extensions(project)
        built = @built or return
        libraries = AndroidLibraries.new(built)
        libraries.call(project, ruby_root: ruby_root(project))
        @judged = libraries.judged
        libraries.carry_cxx_runtime(project, ruby_root: ruby_root(project))
      end

      private def ruby_root(project)
        File.join(project, ROOT)
      end

      private def place_icons(project)
        icon = @app.identity.icon or return

        Icon::ANDROID.each do |density, size|
          place_icon(icon.png(size, "android"), "src/main/res/mipmap-#{density}/ic_launcher.png", project)
        end
      end

      # Refuses the project when a native library Fledge put in it, or a
      # compiled file a gem keeps in its folder in ROOT, needs one that
      # neither Android, nor the runtime, nor the app carries, nor the
      # project lists as its host's (AndroidLinkage), or lists one that
      # none needs, or when its <tt>build.gradle</tt> keeps Ruby's
      # own extensions or the app's built as files from being extracted
      # (AndroidPackaging), read once the host's files are in place, since
      # a host may carry a library, or its own <tt>build.gradle</tt>, too.
      # The rest is Gradle's to build.
      private def finish(project)
        judged = @judged || [] # : Array[[String, String, String, String]]
        checker = AndroidLinkage.new(readers:, host: @app.config.android&.host_libraries || [])
        linkage = judged.empty? ? [] : checker.problems(project, judged) # : Array[String]
        found = [*packaging_problem(project), *linkage, *checker.zipped(project, ruby_root(project), @gem_folders), *checker.unused]
        return if found.empty?

        raise GemError.new("#{@app.name} can't ship for android:\n#{found.map { |problem| "  #{problem}" }.join("\n")}", gems: checker.refused)
      end

      # The refusal AndroidPackaging gives the project's
      # <tt>build.gradle</tt>, and SCRIPT where it applies SCRIPT, named
      # as the host's file where the host replaced Fledge's, or the
      # refusal of a <tt>build.gradle</tt> that is no file, as a host's
      # folder or link to nothing is.
      private def packaging_problem(project)
        libraries = (@built&.targets || {}).values.flat_map(&:libraries)
        extensions = libraries.map { |library| [library.gem, library.feature] } # : Array[[String, String]]
        build = File.join(project, "build.gradle")
        unless File.file?(build)
          return "#{shown('build.gradle')} is not a file, and Gradle builds the project from the file build.gradle, which applies " \
            "#{SCRIPT}."
        end

        text = File.read(build)
        script = File.read(File.join(project, SCRIPT))
        AndroidPackaging.new(extensions.uniq, runtime: runtime_extensions?(project)).refusal(text, shown: shown("build.gradle"), script:)
      end

      # Whether the runtime's own extensions are among the app's native
      # libraries: the runtime's AndroidLibraries::LINKS names one of them
      # (RUNTIME_EXTENSION), where 0.17.0's runtime, which links them into
      # its library, names none.
      private def runtime_extensions?(project)
        links = File.join(ruby_root(project), AndroidLibraries::LINKS)
        File.file?(links) && File.foreach(links).any? { |line| line.split("\t")[1].to_s.start_with?("#{RUNTIME_EXTENSION}.") }
      end

      # The tools that read the app's libraries: the NDK's, or, for a
      # build with no NDK, as in a test, this computer's own.
      private def readers
        ndk = @built&.ndk
        ndk ? Binary::Readers.llvm(ndk.bin) : Binary::Readers.local(Platform.local.os)
      end
    end
  end
end
