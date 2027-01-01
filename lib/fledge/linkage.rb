# frozen_string_literal: true

require "yaml"
require_relative "binary"
require_relative "config/phone"

module Fledge
  # Whether a gem's compiled files would load on the computer an app goes
  # to.
  #
  # A compiled file names the shared libraries the system's loader must
  # find for it. A gem built on a developer's computer can name one only
  # that computer has (nokogiri's vendored libxml2, built from source on a
  # Mac with Homebrew, linked Homebrew's liblzma), and the app would then
  # fail to start everywhere else, with a loader's error that names a gem,
  # which a person who runs the app must never meet.
  #
  # This class reads each compiled file of a gem in the format of the
  # target's own loader, ELF, Mach-O, or PE, since a loader loads no other
  # (Fledge::Binary), and, of those for the app's system and processor,
  # which alone its process loads, names every
  # library one of them needs that neither the target's operating system,
  # nor Fledge's runtime, nor the gem itself provides, nor, on macOS,
  # Windows, and Linux with glibc, a gem it depends on.
  # What the operating system provides is SYSTEM_LIBRARIES, and on Linux
  # also what the project lists as its gems' to load from the
  # distribution (Config::Linux), which a desktop library's
  # wrapper needs; on macOS also what the project has the app ship from
  # the developer's computer (Config::Libraries), which
  # Fledge::ShippedLibraries copies in and judges. On macOS a
  # library the gem carries must also be where its name leads: a file that
  # names <tt>@rpath/libfoo.dylib</tt> or
  # <tt>@loader_path/libfoo.dylib</tt> loads the gem's copy only if dyld
  # would find it there (Fledge::Linkage::Dyld), so a run path into
  # Homebrew's folder does not count, however the copy is named. It judges
  # nothing else: what a gem compiles in, and under what license, is the
  # app's developer's to decide.
  #
  # Use it for each gem an app ships, through Fledge::AppGems.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   package = Fledge::GemPackage.new("sqlite3-2.10.2-x86_64-linux-gnu.gem")
  #   linkage = Fledge::Linkage.new(os: "linux")
  #   linkage.problems(linkage.read("sqlite3 2.10.2", package.contents)) # => []
  #--
  # SPDX-SnippetEnd
  #++
  class Linkage
    # By system (Fledge::Platform#libraries), the patterns of the
    # libraries it provides, which an app need not ship. On musl Linux,
    # those PEP 656 lets a musllinux_1_2 wheel assume, auditwheel 6.8.2's
    # <tt>musllinux-policy.json</tt>: musl's C library, by its own name
    # and Alpine's, and zlib. On Linux, the
    # libraries PEP 600 lets a manylinux wheel assume of every
    # distribution with its glibc: <tt>lib_whitelist</tt> in auditwheel
    # 6.4.2's <tt>manylinux-policy.json</tt>, which is the same for
    # manylinux_2_28 and every later policy, and so for every floor of
    # Fledge's (Fledge::LinuxFloor), and glibc's dynamic loader. On Windows, the API sets, which Windows resolves itself, and
    # <tt>combase.dll</tt>, of every Windows from 8 on, as delvewheel
    # 1.13.2, which repairs Python's Windows wheels as auditwheel repairs
    # Linux's, ignores them (<tt>ignore_regexes</tt> in its
    # <tt>delvewheel/_dll_list.py</tt>); each DLL that list's
    # <tt>ignore_names_x64</tt> or <tt>ignore_names_arm64</tt> names is
    # SYSTEM_DLLS. On macOS, anything in <tt>/usr/lib</tt> and the system's
    # frameworks. On Android, the NDK's public libraries for API 34, the
    # oldest the runtime runs on, as the pinned NDK holds their stubs in
    # <tt>sysroot/usr/lib/TRIPLE/34/</tt>, where
    # bionic's <tt>android-changes-for-ndk-developers.md</tt> ("Private
    # API") says the complete list of public libraries is, since from API
    # 24 Android's linker loads an app no other library of the system's;
    # but <tt>libc++.so</tt>, the system's own C++ runtime, which no app
    # may link, where an app carries the NDK's <tt>libc++_shared.so</tt>.
    SYSTEM_LIBRARIES = {
      "linux" => [
        /\A(?:libGL\.so\.1|libICE\.so\.6|libSM\.so\.6|libX11\.so\.6|libXext\.so\.6|libXrender\.so\.1|libanl\.so\.1|libatomic\.so\.1|libc\.so\.6|libdl\.so\.2|libexpat\.so\.1|libgcc_s\.so\.1|libglib-2\.0\.so\.0|libgobject-2\.0\.so\.0|libgthread-2\.0\.so\.0|libm\.so\.6|libnsl\.so\.1|libpthread\.so\.0|libresolv\.so\.2|librt\.so\.1|libstdc\+\+\.so\.6|libutil\.so\.1|libz\.so\.1)\z/,
        /\Ald-linux[-\w.]*\.so\.\d\z/,
      ],
      "linux-musl" => [/\A(?:libc\.so|libc\.musl-(?:x86_64|aarch64)\.so\.1|libz\.so\.1)\z/, /\Ald-musl-(?:x86_64|aarch64)\.so\.1\z/],
      "android" => [
        /\A(?:libEGL|libGLESv1_CM|libGLESv2|libGLESv3|libOpenMAXAL|libOpenSLES|libaaudio|libamidi|libandroid|libbinder_ndk|libc|libcamera2ndk|libdl|libicu|libjnigraphics|liblog|libm|libmediandk|libnativehelper|libnativewindow|libneuralnetworks|libstdc\+\+|libsync|libvulkan|libz)\.so\z/,
      ],
      "darwin" => [%r{\A/usr/lib/[^/]+\.dylib\z}, %r{\A/System/Library/Frameworks/}],
      "windows" => [/\Aapi-ms-win-[a-z0-9-]+\.dll\z/i, /\Acombase\.dll\z/i],
      "windows-arm64" => [/\Aapi-ms-win-[a-z0-9-]+\.dll\z/i, /\Acombase\.dll\z/i],
    }.freeze

    # The libraries of glibc itself among those SYSTEM_LIBRARIES lets
    # every glibc Linux provide: the C library, the libraries glibc
    # ships beside it, and its dynamic loader. musl
    # Linux has none of them (musl's own C library is +libc.so+, or
    # Alpine's <tt>libc.musl-ARCH.so.1</tt>), so a file that needs one
    # was built for glibc, as a gem for plain <tt>x86_64-linux</tt> often
    # is, which RubyGems 4.1.0.beta2 installs on musl when nothing more
    # fitting is published (Gem::Platform#=== in its
    # <tt>rubygems/platform.rb</tt>, lines 216 and 217).
    GLIBC = /\A(?:libanl\.so\.1|libc\.so\.6|libdl\.so\.2|libm\.so\.6|libnsl\.so\.1|libpthread\.so\.0|libresolv\.so\.2|librt\.so\.1|libutil\.so\.1|ld-linux[-\w.]*\.so\.\d)\z/

    # The file that holds SYSTEM_DLLS.
    WINDOWS_DLLS = File.join(File.dirname(__FILE__), "linkage", "windows.yml")

    # By system (Fledge::Platform#libraries), the lowercase names of the
    # DLLs in System32 on every Windows a Fledge app runs on: on x64, every
    # DLL with exports that delvewheel 1.13.2 found there on the
    # installation discs of x64 Windows 7 SP1, 8, 8.1, 10, and 11, and on
    # ARM64, every ARM64 DLL it found there on ARM64 Windows 10 and 11
    # (<tt>ignore_names_x64</tt> and <tt>ignore_names_arm64</tt> in its
    # <tt>delvewheel/_dll_list.py</tt>), which
    # <tt>tasks/windows_dlls.rb</tt> writes into
    # <tt>linkage/windows.yml</tt>. Windows 11 is Fledge's floor, so an
    # older Windows's list assumes less than the floor gives, never more.
    # Microsoft's Visual C++ runtime (<tt>vcruntime140.dll</tt>,
    # <tt>msvcp140.dll</tt>) is in none of them: a computer has it only
    # once something installed the Visual C++ Redistributable.
    SYSTEM_DLLS = YAML.load_file(WINDOWS_DLLS).transform_values { |names| Set.new(names) }.freeze

    # The DLLs of Microsoft's Visual C++ runtime from Visual Studio 2015
    # on, which a DLL built with Visual Studio needs unless it links the
    # runtime statically, and which Windows does not include: those
    # PyInstaller collects as the VC14 runtime (<tt>_win_includes</tt> in
    # its <tt>PyInstaller/depend/dylib.py</tt> at abed52cc, lines 150 to
    # 165).
    VISUAL_C_RUNTIME = /\A(?:concrt140|msvcp140(?:_1|_2|_atomic_wait|_codecvt_ids)?|vccorlib140|vcruntime140(?:_1)?|vcamp140|vcomp140)\.dll\z/i

    # The DLLs of GCC's C++ runtime, which a file that MSYS2's GCC linked
    # for x64 Windows needs unless the runtime is linked into it, and which
    # nothing on a computer without MSYS2 provides: the C++ standard
    # library, GCC's own helpers, and the threads library both need. A gem
    # that Fledge compiles has them linked in (NativeBuild::GccRuntime).
    GCC_RUNTIME = /\A(?:libstdc\+\+-6|libgcc_s_seh-1|libwinpthread-1)\.dll\z/i

    # A Windows Ruby's DLL, such as x64-ucrt-ruby410.dll.
    RUBY_DLL = /\A[\w-]*-ruby\d+\.dll\z/i

    # A library a file names that the gem carries, for a refusal: the
    # name, where the gem carries it, the run paths the file has, and the
    # folder one would have to lead to (empty for a name relative to the
    # file), and the run paths Fledge took out of the file because they
    # lead to folders of other computers (Fledge::RunPaths).
    class Carried < Data.define(:library, :copies, :searched, :folder, :removed)
    end

    # Creates the check.
    #
    # [os] The operating system the app is for (Fledge::Platform#os).
    # [cpu] The processor the app's Ruby runs on (Fledge::Platform#cpu),
    #       whose process loads no code for another: a file whose
    #       Binary#architectures do not include it is not judged, and
    #       provides no library. +nil+ judges every file, as an Android
    #       app's are, each placed in the folder of the ABI it is for,
    #       where Android would load it.
    # [provided] The file names of the shared libraries the runtime
    #            ships, which a compiled file may need too.
    # [system] The file names of the libraries the project lists as
    #          provided where the app goes, which a compiled file may need
    #          too, and #unused names when none does: on Linux, those its
    #          gems load from the distribution
    #          (Config::Linux#system_libraries); on Android, those the
    #          app's host adds through its own Gradle dependencies
    #          (Config::Phone#host_libraries).
    # [visual_c_runtime] How the app comes by Microsoft's Visual C++
    #                    runtime (Config::Windows#visual_c_runtime), or
    #                    +nil+ for not at all: with a way chosen, a DLL of
    #                    VISUAL_C_RUNTIME is no gem's problem, and
    #                    #visual_c_libraries names it.
    # [shipped] On macOS, the file names of the libraries the project
    #           has the app ship from this computer
    #           (Config::Libraries): a need of one, by any
    #           path, is no gem's problem, since Fledge::ShippedLibraries
    #           copies it in and makes the file load the copy.
    def initialize(os:, cpu: nil, provided: [], system: [], visual_c_runtime: nil, shipped: [])
      @system = SYSTEM_LIBRARIES.fetch(os)
      @shipped = (os == "darwin") ? shipped : []
      @cpu = cpu
      @dlls = SYSTEM_DLLS.fetch(os, Set.new)
      @os = os
      @provided = provided.map(&:downcase)
      @declared = system
      @needed = [] # : Array[String]
      @visual_c_runtime = visual_c_runtime
      @visual_c = [] # : Array[String]
      @dlls_to_load = DllsToLoad.new
    end

    # The DLLs of Microsoft's Visual C++ runtime that the files #problems
    # judged need, by the name the first of them gives each, which the
    # app carries or the computer it goes to has, as the project chose
    # (Config::Windows#visual_c_runtime): empty when it chose neither.
    # Ask after #problems has judged every gem.
    def visual_c_libraries
      @visual_c.uniq(&:downcase)
    end

    # Reads the compiled files of the gem that a message calls +label+ among
    # +files+ (paths relative to its folder, and their bytes) that the app's
    # process could load, for #problems to judge. +name+ is the gem's name,
    # where that is not its label.
    #
    # A file for another processor than the app's (+cpu+) is left out, as a
    # gem for every platform carries one library for each and loads its own
    # (<tt>lib/libraylib.aarch64.so</tt> beside
    # <tt>lib/libraylib.x86_64.so</tt>), and so is one for another system.
    # A file that needs another Ruby's DLL is built for that Ruby, as a gem
    # precompiled for several Ruby versions ships one file for each
    # (<tt>lib/nokogiri/3.4/nokogiri.so</tt>), and the runtime's Ruby never
    # loads it, so it is set apart (GemBinaries#for_other_rubies) and not
    # judged.
    #
    # +beside+ holds the other files of the gem's folder, by path, each as
    # a proc that reads its bytes: a git or path gem's compiled files may
    # load a library from there that its gemspec does not list, as Lota's
    # extension, built in a clone of Lota, loads the libraries a task of
    # Lota's built under its tmp/. A library there that a file loads
    # (on macOS where dyld's run paths lead; on Linux the one in a folder
    # its run path lists, else any of that name; on Windows any of that
    # name) provides the need, and is read too, with what it loads in turn;
    # GemBinaries#libraries names those, which the app then carries. The
    # rest of +beside+ is never read.
    #
    # +removed+ holds, by path, the run paths Fledge took out of a file
    # (Fledge::RunPaths#removed), which +files+ no longer has, so that
    # the refusal of a library that only one of them reached says so.
    #
    # +compiled+ says that Fledge compiled the gem, which changes what its
    # developer can do about a need of GCC's C++ runtime (GCC_RUNTIME).
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   lota = linkage.read("lota 0.8.0", files, beside: { "tmp/lib/libSDL3.so.0" => -> { bytes } })
    #   lota.libraries # => ["tmp/lib/libSDL3.so.0"]
    #--
    # SPDX-SnippetEnd
    #++
    def read(label, files, name: label, beside: {}, removed: {}, compiled: false)
      binaries, libraries = with_beside(loadable(files), beside)
      for_other_rubies = binaries.select { |_, binary| another_ruby?(binary, binaries.keys) }.keys
      GemBinaries.new(name:, label:, files: binaries.except(*for_other_rubies), for_other_rubies:, libraries:, removed:, compiled:)
    end

    # Why +gem+ (the GemBinaries #read gave) would not load where the app
    # goes, one sentence for each file and each way it would fail, which
    # names the file once and every library that fails that way, or
    # none.
    #
    # +dependencies+ holds the GemBinaries of each gem that +gem+ depends on,
    # directly or through others. When the gem's Ruby requires those gems
    # before its extension, as Ferro's does, a need that one of their
    # libraries answers by name (#loaded_by_name?) finds it in the process,
    # before the loader looks at any file, +gem+'s copy of the library
    # included. This check takes that order for granted. On Windows it's not
    # enough, since there a gem's Ruby also has to load its DLLs by path, so a
    # need that one of their DLLs answers is one that #warnings tells of.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   linkage = Fledge::Linkage.new(os: "linux", provided: ["libcrypt.so.2"])
    #   linkage.problems(linkage.read("mystery 1.0.0", { "lib/mystery.so" => File.binread("mystery.so") })).first
    #   # => "mystery 1.0.0's lib/mystery.so needs libxml2.so.2, which neither linux, nor Fledge's runtime, nor ..."
    #--
    # SPDX-SnippetEnd
    #++
    def problems(gem, dependencies = [])
      dyld = Dyld.new(gem.files) if @os == "darwin"
      loaded = dependencies.flat_map(&:sonames)
      gem.files.flat_map do |path, binary|
        glibc = glibc_need(binary)
        next [built_for_glibc(gem.label, path, glibc)] if glibc

        needs = binary.needed.reject { |library| system?(library) || provided?(library) || loaded_by_name?(library, loaded) }
        refusals = needs.filter_map do |library|
          next unreached(path, library, dyld, gem) if dyld && gem.carried(library)

          refusal(path, library, gem, dependencies) unless loaded_by_name?(library, gem.sonames)
        end
        refusals.group_by(&:first).map { |kind, found| __send__(kind, gem.label, path, found.map(&:last)) }
      end
    end

    # What the app needs beyond its files to load what the files #problems
    # judged need, as sentences for whoever builds it: on Windows, that
    # the DLLs of the gems that need another gem's are loaded in time
    # (DllsToLoad). Ask after #problems has judged every gem.
    def warnings
      @dlls_to_load.warnings
    end

    # Of +files+ (paths and bytes), those in the format of the system's
    # loader, and for that system and the app's processor, read.
    private def loadable(files)
      found = files.select { |_, content| Binary.format_of(content.byteslice(0, 8).to_s) == Binary::LOADED_BY.fetch(@os) }
      Binary.parse(found).select { |_, binary| native?(binary) && binary.for_system?(@os) }
    end

    # +binaries+, with each file of +beside+ that one of them loads, and
    # each that those load, until none loads another, sorted by path, and
    # the paths of the files of +beside+ that it added.
    private def with_beside(binaries, beside)
      added = [] # : Array[String]
      loop do
        wanted = loaded_beside(binaries, beside)
        return [binaries.sort.to_h, added.sort] if wanted.empty?

        binaries = binaries.merge(loadable(wanted.to_h { |path| [path, beside.fetch(path).call] }))
        added.concat(wanted.select { |path| binaries.key?(path) })
        beside = beside.except(*wanted)
      end
    end

    # The paths in +beside+ of the libraries +binaries+ need and do not
    # provide themselves: on macOS where dyld would look, and elsewhere as
    # #found_beside finds them.
    private def loaded_beside(binaries, beside)
      names = binaries.keys.map { |path| File.basename(path).downcase }
      needs = [] # : Array[[String, String]]
      binaries.each do |path, binary|
        binary.needed.each { |library| needs << [path, library] unless system?(library) || names.include?(File.basename(library).downcase) }
      end
      return [] if needs.empty? || beside.empty?

      if @os == "darwin"
        dyld = Dyld.new(binaries, others: beside.keys)
        found = [] # : Array[String]
        needs.each do |path, library|
          target = dyld.resolve(path, library)
          found << target if target.is_a?(String) && beside.key?(target)
        end
        found.uniq
      else
        needs.flat_map { |path, library| found_beside(path, binaries.fetch(path), library, beside) }.uniq
      end
    end

    # The paths in +beside+ of the library +library+ that the file at
    # +path+, read as +binary+, loads: on Linux, the first file of that
    # name in a folder its run paths list, as the loader looks there
    # first, so a copy of the library elsewhere in the gem's folder (a
    # dependency's build tree) is not one it loads; or, with none there,
    # every file of that name, which the gem's Ruby may load first by its
    # path. A PE file names no run paths.
    private def found_beside(path, binary, library, beside)
      name = File.basename(library)
      led = binary.rpaths.lazy.map { |folder| Pathname(folder.gsub(/\$(?:\{ORIGIN\}|ORIGIN)/, File.dirname(path))).join(name).cleanpath.to_s }
      first = led.find { |candidate| beside.key?(candidate) }
      first ? [first] : beside.keys.select { |other| File.basename(other).downcase == name.downcase }
    end

    # Why the libraries the project listed as provided where the app goes
    # (+system+: the Linux distribution's, or an Android host's) are
    # wrong, one sentence for each that none of the files #problems
    # judged needed beyond what the system, the runtime, and the gems or
    # the app's native libraries provide, or none. Ask after #problems
    # has judged every gem.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   linkage = Fledge::Linkage.new(os: "linux", system: ["libgtk-3.so.0"])
    #   linkage.problems(linkage.read("plain 1.0.0", { "lib/plain.rb" => "" })) # => []
    #   linkage.unused.first
    #   # => "fledge.kdl's linux system-libraries lists libgtk-3.so.0, which none of the gems' compiled files needs ..."
    #--
    # SPDX-SnippetEnd
    #++
    def unused
      (@declared - @needed).map do |library|
        if @os == "android"
          next "fledge.kdl's android host-libraries lists #{library}, which none of the app's native libraries, nor the gems' " \
            "compiled files, needs beyond what Android, Fledge's runtime, and the app's own native libraries provide. Remove it."
        end

        "fledge.kdl's linux system-libraries lists #{library}, which none of the gems' compiled files needs beyond what every " \
          "Linux distribution, Fledge's runtime, and the gems themselves provide. Remove it."
      end
    end

    # Whether +library+ is a name that one of the libraries the gem or
    # those it depends on carry gives itself (+loaded+, each one's
    # Binary#soname), by which the loader gives the need that library
    # once it is in the process: glibc's, on +linux+ (not
    # musl's, whose source was not read for it), for any name equal to a
    # loaded library's SONAME (_dl_map_object in glibc 2.39's
    # <tt>elf/dl-load.c</tt>, lines 1959 to 1985), dyld's for an
    # <tt>@rpath/</tt> name equal to a loaded image's install name, before
    # it searches a run path (Loader::getLoader in dyld-1378's
    # <tt>Loader.cpp</tt>, lines 797 to 808). Whether it is loaded
    # first is in the gems' Ruby, which this check does not read.
    private def loaded_by_name?(library, loaded)
      return false unless loaded.include?(library)

      @os == "linux" || (@os == "darwin" && library.start_with?("@rpath/"))
    end

    # Whether the app's process could load +binary+ (Binary#for?), or
    # no processor was asked for.
    private def native?(binary)
      cpu = @cpu
      cpu.nil? || binary.for?(cpu)
    end

    # Whether +binary+, one of the files of a gem at +paths+, is built for
    # another Ruby than the app's: it needs a Ruby's DLL that neither the
    # runtime nor the gem has.
    private def another_ruby?(binary, paths)
      binary.needed.any? do |library|
        library.match?(RUBY_DLL) && !provided?(library) && paths.none? { |path| File.basename(path).casecmp?(library) }
      end
    end

    # Whether the runtime ships +library+.
    private def provided?(library)
      @provided.include?(File.basename(library).downcase)
    end

    # Whether the operating system provides +library+.
    private def system?(library)
      @dlls.include?(library.downcase) || @system.any? { |pattern| pattern.match?(library) }
    end

    # How the file of +gem+ at +path+ would fail to load +library+
    # (#unprovided), or +nil+ when +gem+ carries it, or something else gives
    # it, as a DLL of one of +dependencies+ does on Windows (#borrowed). What
    # a gem carries is noted for #warnings. A DLL that only +gem+ has, for
    # another Ruby, is not refused either.
    private def refusal(path, library, gem, dependencies)
      own = gem.carried(library)
      refused = unprovided(library, gem.compiled) unless own
      dll = own || (borrowed(library, dependencies) if refused)
      @dlls_to_load.add(gem.file(path), dll) if dll
      refused unless dll || gem.carries_for_another_ruby?(library)
    end

    # On Windows, the file that answers the need of +library+ among those of
    # +dependencies+, or +nil+. Elsewhere a loaded library answers by the name
    # it gives itself (#loaded_by_name?), not by its file's.
    private def borrowed(library, dependencies)
      dependencies.lazy.filter_map { |dependency| dependency.carried(library) }.first if @os.start_with?("windows")
    end

    # How the file would fail to load +library+, which nothing provides:
    # the name of the method that words the refusal and the library, or
    # +nil+ when the project listed it as the Linux distribution's
    # (Config::Linux), as one the macOS app ships (Config::Libraries), or
    # as a library of the Visual C++ runtime whose way into the app the
    # project chose, which #visual_c_libraries then names.
    private def unprovided(library, compiled)
      if @declared.include?(library)
        @needed |= [library]
        return
      end
      return if @shipped.include?(File.basename(library))

      return [library.match?(Config::Phone::LIBRARY) ? :refuse_android_host : :refuse_android, library] if @os == "android"

      if library.match?(VISUAL_C_RUNTIME)
        @visual_c << library if @visual_c_runtime
        return @visual_c_runtime ? nil : [:refuse_visual_c, library]
      end

      return [compiled ? :refuse_gcc_compiled : :refuse_gcc, library] if @os == "windows" && library.match?(GCC_RUNTIME)

      [:refuse_unprovided, library]
    end

    # "a", "a and b", or "a, b, and c".
    private def list(names)
      return names.first.to_s if names.one?

      (names.size == 2) ? names.join(" and ") : "#{names.first(names.size - 1).join(', ')}, and #{names.last}"
    end

    # Why the file at +path+ would not load +libraries+, which nothing
    # provides: one refusal for the file, which names the gem and the
    # file once, since its advice is the same for every library.
    private def refuse_unprovided(label, path, libraries)
      them = libraries.one? ? "it" : "them"
      problem = "#{label}'s #{path} needs #{list(libraries)}, which neither #{@os}, nor Fledge's runtime, nor the gem itself provides, so " \
        "the app could not load #{them} on another computer. Build the gem so that it carries " \
        "#{libraries.one? ? 'the library' : 'the libraries'}, or links #{them} statically"
      case Binary::LOADED_BY.fetch(@os)
      when :elf
        "#{problem}, or, when every computer the app goes to has #{them} from its Linux distribution, list " \
          "#{them} in fledge.kdl as linux { system-libraries #{libraries.map(&:inspect).join(' ')} }."
      when :macho
        "#{problem}, or, if you may distribute #{them}, list #{them} in fledge.kdl as " \
          "#{Config::AdditionalLicenseObligations.block("libraries #{libraries.map { |library| File.basename(library).inspect }.join(' ')}")} to have the app ship " \
          "#{them} from this computer."
      else "#{problem}."
      end
    end

    # On musl Linux, the first library of GLIBC that +binary+ needs and
    # the project did not list as the distribution's, or +nil+.
    private def glibc_need(binary)
      return unless @os == "linux-musl"

      binary.needed.find { |library| library.match?(GLIBC) && !@declared.include?(library) }
    end

    # Why the file at +path+, which needs +library+ of glibc, would not
    # load on musl Linux: once for the file, since what else it needs is
    # no matter while it was built for glibc, and with advice a
    # developer on musl can follow, which listing the library under
    # <tt>linux { system-libraries }</tt> is not. Bundler's
    # +force_ruby_platform+ is its Gemfile option for installing a gem
    # from its source in place of a build for a platform
    # (<tt>bundler/man/gemfile.5.ronn</tt> in Bundler 4.0.20, lines 261
    # to 263).
    private def built_for_glibc(label, path, library)
      "#{label}'s #{path} needs #{library}, of glibc, so it was built for Linux with glibc, and could not load on Linux with " \
        "musl, which has no glibc. Use a build of the gem for musl Linux, or, if the gem's source compiles here, have Bundler " \
        "install the gem from its source, with force_ruby_platform: true on its line in the Gemfile."
    end

    # Why the file at +path+ would not load +libraries+ on an Android
    # phone, for the names no host's library could have there (not
    # glibc's <tt>libc.so.6</tt>, say, which no host can add).
    private def refuse_android(label, path, libraries)
      them = libraries.one? ? "it" : "them"
      "#{label}'s #{path} needs #{list(libraries)}, which neither Android, nor Fledge's runtime, nor the app's own native " \
        "libraries provide, so the app could not load #{them} on a phone. Build the gem so that it carries " \
        "#{libraries.one? ? 'the library' : 'the libraries'}, or links #{them} statically."
    end

    # As #refuse_android, for names a host's library could have there
    # (Config::Phone::LIBRARY), with the key by which the project lists
    # them as its host's (Config::Phone#host_libraries).
    private def refuse_android_host(label, path, libraries)
      them = libraries.one? ? "it" : "them"
      refuse_android(label, path, libraries).delete_suffix(".") + ", or, when the app's host adds #{them} through " \
        "its own Gradle dependencies, list #{them} in fledge.kdl as android { host-libraries #{libraries.map(&:inspect).join(' ')} }."
    end

    # Why the file at +path+ would not load +libraries+, DLLs of the
    # Visual C++ runtime, when the project chose no way for the app to
    # come by them.
    private def refuse_visual_c(label, path, libraries)
      "#{label}'s #{path} needs #{list(libraries)}, of Microsoft's Visual C++ runtime, which Windows does not include, so the app could " \
        "not load #{libraries.one? ? 'it' : 'them'} on a computer without the Visual C++ Redistributable. Write " \
        "#{Config::AdditionalLicenseObligations::BLOCK_VISUAL_C} in fledge.kdl to copy the runtime from this computer into the app, under the " \
        "Microsoft Software License Terms for licensed Visual Studio users, which are yours to read and comply with, or windows { visual-c-runtime central } if every computer the " \
        "app goes to has the Redistributable; or use a build of the gem that links the runtime statically (/MT)."
    end

    # Why the file at +path+, which came compiled, would not load
    # +libraries+, DLLs of GCC's C++ runtime.
    private def refuse_gcc(label, path, libraries)
      "#{gcc_need(label, path, libraries)} The gem arrived compiled: have fledge build compile it from its source, which links " \
        "GCC's runtime into it, with force_ruby_platform: true on its line in the Gemfile."
    end

    # The same for a file that Fledge compiled, whose link did not search
    # the folder that holds GCC's static libraries (NativeBuild::GccRuntime).
    private def refuse_gcc_compiled(label, path, libraries)
      "#{gcc_need(label, path, libraries)} fledge build puts GCC's static libraries in the folder where a build that mkmf writes " \
        "looks first, RbConfig::CONFIG[\"libdir\"], and this gem's build doesn't look there: have its link search that folder, or " \
        "link GCC's runtime statically."
    end

    private def gcc_need(label, path, libraries)
      "#{label}'s #{path} needs #{list(libraries)}, of GCC's C++ runtime, which MSYS2 has and neither Windows nor Fledge's runtime " \
        "does, so the app could not load #{libraries.one? ? 'it' : 'them'} on another computer."
    end

    # How dyld would not find +library+, which the file at +path+ names
    # and +gem+ carries: the name of the method that
    # words the refusal and what it needs, or +nil+ when dyld would find
    # it, or when where it looks depends on where the gem sits in the app
    # (Fledge::Linkage::Dyld).
    private def unreached(path, library, dyld, gem)
      return unless Dyld.relative?(library) && dyld.resolve(path, library).nil?

      copies = gem.paths.select { |copy| File.basename(copy).casecmp?(File.basename(library)) }
      none = [] # : Array[String]
      return [:refuse_unplaced, Carried.new(library, copies, none, "", none)] unless library.start_with?("@rpath/")

      folder = copies.first.to_s.delete_suffix("/#{library.delete_prefix('@rpath/')}")
      [:refuse_unreached, Carried.new(library, copies, dyld.run_paths(path), folder, gem.removed.fetch(path, []))]
    end

    # Why dyld would not search where the gem carries +found+: for each,
    # the library the file at +path+ names by <tt>@rpath/</tt>, where
    # the gem carries it, the run paths the file has, and the folder one
    # would have to lead to.
    private def refuse_unreached(label, path, found)
      searched = found.first.searched
      them = found.one? ? "it" : "them"
      "#{label}'s #{path} needs #{list(found.map(&:library))}, which the gem carries at #{found.flat_map(&:copies).join(', ')}, but " \
        "none of the run paths dyld would search for #{them} (#{searched.empty? ? 'it has none' : searched.join(', ')}) " \
        "leads there, so the app could not load #{them} on another computer.#{took_out(found.flat_map(&:removed).uniq)} Give the file a run " \
        "path that does, such as #{list(found.map { |entry| loader_path(path, entry.folder) }.uniq)} (install_name_tool -add_rpath), or " \
        "build the gem so that it has one."
    end

    # The sentence that says Fledge took +removed+ out of a file's run
    # paths, or none: each leads to a folder that is not relative to the
    # file, so it leads somewhere else on every computer the app goes to.
    private def took_out(removed)
      return "" if removed.empty?

      " Fledge took #{list(removed)} out of its run paths, because a run path that isn't relative to the file (@loader_path) leads " \
        "to a different folder on each computer the app goes to."
    end

    # Why dyld would not find +found+: for each, the library the file at
    # +path+ names relative to itself and where the gem carries it.
    private def refuse_unplaced(label, path, found)
      many = found.size > 1
      carried = found.map { |entry| "#{File.basename(entry.library)} at #{entry.copies.join(', ')}" }
      "#{label}'s #{path} needs #{list(found.map(&:library))}, which #{many ? 'are' : 'is'} not there: the gem carries " \
        "#{list(carried)}, so the app could not load #{many ? 'them' : 'it'} on another computer. Build the gem so that the file names " \
        "#{many ? 'them' : 'the library'} where #{many ? 'they are' : 'it is'}, such as " \
        "#{list(found.map { |entry| loader_path(path, entry.copies.first.to_s) })}."
    end

    # +target+, a path in the gem's folder, as the file at +path+ reaches
    # it from <tt>@loader_path</tt>.
    private def loader_path(path, target)
      relative = Pathname(target).relative_path_from(Pathname(File.dirname(path))).to_s
      (relative == ".") ? "@loader_path" : "@loader_path/#{relative}"
    end
  end
end

require_relative "linkage/dlls_to_load"
require_relative "linkage/dyld"
require_relative "linkage/gem_binaries"
require_relative "linkage/gem_file"
