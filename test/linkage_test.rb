# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"

# Whether a gem's compiled files would load on the computer an app goes
# to (Fledge::Linkage): files LLVM's linker made
# (test/support/binaries.rb), read with the tools here.
# test/integration/linkage_mach_o_test.rb has Xcode's clang link the
# Mach-O files dyld's run paths are judged by.
class LinkageTest < Minitest::Test
  # The DLLs that a warning lists.
  LISTED = /has loaded (?:it|them): (.*?)\. Some gems/

  def problems(os, files, provided: [])
    judge(Fledge::Linkage.new(os:, provided:), "linked 1.0.0", files)
  end

  # What +linkage+ finds wrong with the gem named +label+.
  def judge(linkage, label, files, **)
    linkage.problems(linkage.read(label, files, **))
  end

  def test_a_gem_without_compiled_code_has_nothing_to_load
    assert_empty problems("linux", { "lib/plain.rb" => "puts 'ELF'\n", "LICENSE" => "MIT\n" })
  end

  # A compiled file that needs a library neither the operating system,
  # the runtime, nor the gem itself has would not load on the computer
  # the app goes to: a gem compiled against the build machine's own
  # libxml2, say.
  def test_a_library_no_one_ships_keeps_a_gem_from_shipping
    linux = problems("linux", {
"lib/ext.so" => Binaries.elf(needed: %w[libc.so.6 libcrypt.so.2 libxml2.so.2 libown.so]),
"lib/libown.so" => Binaries.elf(needed: ["libm.so.6"]),
}, provided: ["libcrypt.so.2"])
    assert_equal [
"linked 1.0.0's lib/ext.so needs libxml2.so.2, which neither linux, nor Fledge's runtime, nor the gem itself, " \
  "nor a gem it depends on provides, so the app could not load it on another computer. Build the gem so that it carries the library, depends " \
  "(add_dependency in its gemspec) on a gem that carries it, or links it statically, or, when every computer the app goes to has it from its Linux distribution, list it in fledge.kdl " \
  "as linux { system-libraries \"libxml2.so.2\" }.",
], linux
  end

  # A git or path gem's compiled file may load a library from its folder
  # that its gemspec does not list: Lota's
  # extension, built in a clone of Lota, loads the libraries a task of
  # Lota's built under tmp/. Such a library provides the need and is
  # judged in turn, and a file of the folder that no judged file loads is
  # never read.
  def test_a_library_beside_the_gems_files_that_a_file_loads_provides_the_need_and_is_judged
    ext = { "lib/ext.so" => Binaries.elf(needed: %w[libc.so.6 libcrypt.so.2 libxml2.so.2 libown.so]) }
    read = []
    beside = lambda do |files|
      files.to_h { |path, content| [path, -> { (read << path) && content }] }
    end
    linkage = -> { Fledge::Linkage.new(os: "linux", provided: ["libcrypt.so.2"]) }

    assert_empty judge(linkage.call, "linked 1.0.0", ext, beside: beside.call(
      "tmp/installdir/lib/libxml2.so.2" => Binaries.elf(needed: ["libm.so.6"]),
      "tmp/installdir/lib/libown.so" => Binaries.elf(needed: ["libm.so.6"]),
      "test/fixtures/unloaded.so" => Binaries.elf(needed: %w[libc.so.6 libxml2.so.2 libpq.so.5]),
    ))
    assert_equal ["tmp/installdir/lib/libown.so", "tmp/installdir/lib/libxml2.so.2"], read.sort, "the fixture no file loads is never read"

    refused = judge(linkage.call, "linked 1.0.0", ext, beside: beside.call(
      "tmp/installdir/lib/libxml2.so.2" => Binaries.elf(needed: %w[libc.so.6 libxml2.so.2 libpq.so.5]),
      "tmp/installdir/lib/libown.so" => Binaries.elf(needed: ["libm.so.6"]),
    ))
    assert_equal 1, refused.size, refused.join("\n")
    assert_includes refused.first, "linked 1.0.0's tmp/installdir/lib/libxml2.so.2 needs libpq.so.5, which neither linux"
  end

  # The app carries the libraries beside the gem's files that provided a
  # need, with what they load in turn, and no other file of the folder.
  def test_the_libraries_beside_the_gems_files_that_provided_a_need_are_named_for_the_gem
    ext = { "lib/ext.so" => Binaries.elf(needed: %w[libc.so.6 libxml2.so.2]) }
    beside = {
      "tmp/lib/libxml2.so.2" => -> { Binaries.elf(needed: %w[libcrypt.so.2 libc.so.6]) },
      "tmp/lib/libcrypt.so.2" => -> { Binaries.elf(needed: ["libm.so.6"]) },
      "test/fixtures/unloaded.so" => -> { raise "never read" },
    }
    linkage = Fledge::Linkage.new(os: "linux")

    linked = linkage.read("linked 1.0.0", ext, beside:)

    assert_empty linkage.problems(linked)
    assert_equal %w[tmp/lib/libcrypt.so.2 tmp/lib/libxml2.so.2], linked.libraries
  end

  # On Linux a file loads a library from the folders its run path names
  # before any other: Lota's extension finds LÖVE's libraries in
  # tmp/dependencies/installdir/lib, where $ORIGIN leads, though copies of
  # them sit in each dependency's build tree. The app carries that one;
  # a file whose run path leads to none still finds one of that name.
  def test_a_library_beside_the_gems_files_is_the_one_a_linux_files_run_path_leads_to
    xml = -> { Binaries.elf(needed: ["libm.so.6"]) }
    beside = { "tmp/build/libxml2.so.2" => xml, "tmp/installdir/lib/libxml2.so.2" => xml, "vendor/libxml2.so.2" => xml }
    files = { "lib/ext.so" => Binaries.elf(needed: %w[libc.so.6 libxml2.so.2], runpath: "$ORIGIN/../tmp/installdir/lib:/opt/xml/lib") }
    linkage = Fledge::Linkage.new(os: "linux")

    led = linkage.read("led 1.0.0", files, beside:)
    unled = linkage.read("unled 1.0.0", { "lib/ext.so" => Binaries.elf(needed: %w[libc.so.6 libxml2.so.2]) }, beside:)

    assert_empty linkage.problems(led) + linkage.problems(unled)
    assert_equal ["tmp/installdir/lib/libxml2.so.2"], led.libraries
    assert_equal beside.keys.sort, unled.libraries
  end

  # On macOS a library beside the gem's files provides a need only where
  # dyld would look for it, and a library of that name elsewhere does not.
  def test_a_dylib_beside_the_gems_files_provides_the_need_only_where_dyld_looks
    raygui = { "lib/raygui.arm64.dylib" => Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib @loader_path/libraylib.600.dylib]) }
    raylib = Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib], install_name: "@loader_path/libraylib.600.dylib")
    linkage = Fledge::Linkage.new(os: "darwin")

    assert_empty judge(linkage, "linked 1.0.0", raygui, beside: { "lib/libraylib.600.dylib" => -> { raylib } })
    refused = judge(linkage, "linked 1.0.0", raygui, beside: { "vendor/libraylib.600.dylib" => -> { raylib } })
    assert_equal 1, refused.size, refused.join("\n")
  end

  def test_a_dylib_that_is_not_where_a_file_names_it_is_refused_with_where_it_is
    found = problems("darwin", {
      **raygui_macho("@loader_path"),
      "vendor/libraylib.600.dylib" => raylib_macho("@loader_path").values.first,
    })

    assert_equal 1, found.size, found.join("\n")
    assert_includes found.first, "@loader_path/libraylib.600.dylib, which is not there: the gem carries libraylib.600.dylib at vendor/libraylib.600.dylib"
  end

  # A file that needs several libraries nothing provides is one entry,
  # naming the gem and the file once, then the libraries, and the
  # advice once, as the same file needs every one of them rebuilt.
  def test_a_file_that_needs_several_unprovided_libraries_is_one_refusal
    linux = problems("linux", { "lib/ext.so" => Binaries.elf(needed: %w[libc.so.6 libxml2.so.2 libpq.so.5 libyaml-0.so.2]) })
    assert_equal [
"linked 1.0.0's lib/ext.so needs libxml2.so.2, libpq.so.5, and libyaml-0.so.2, which neither linux, nor Fledge's " \
  "runtime, nor the gem itself, nor a gem it depends on provides, so the app could not load them on another computer. Build the gem so that it " \
  "carries the libraries, depends (add_dependency in its gemspec) on a gem that carries them, or links them statically, or, when every computer the app goes to has them from its Linux " \
  "distribution, list them in fledge.kdl as linux { system-libraries \"libxml2.so.2\" \"libpq.so.5\" \"libyaml-0.so.2\" }.",
], linux

    two = problems("linux", { "lib/ext.so" => Binaries.elf(needed: %w[libc.so.6 libxml2.so.2 libpq.so.5]) })
    assert_equal 1, two.size
    assert_includes two.first, "needs libxml2.so.2 and libpq.so.5, which"

    other = problems("linux", {
      "lib/a.so" => Binaries.elf(needed: %w[libc.so.6 libxml2.so.2 libpq.so.5]),
      "lib/b.so" => Binaries.elf(needed: %w[libc.so.6 libpq.so.5]),
    })
    assert_equal 2, other.size
  end

  def test_the_same_goes_for_dlls_and_an_androids_libraries
    windows = problems("windows", { "lib/ext.so" => Binaries.pe(needed: %w[KERNEL32.dll libxml2-16.dll libgmp-10.dll]) })
    assert_equal 1, windows.size
    assert_includes windows.first, "lib/ext.so needs libxml2-16.dll and libgmp-10.dll, which neither windows"

    android = problems("android", { "ext/libheld.so" => Binaries.elf(needed: %w[libc.so.6 libxml2.so.2 libSDL3.so]) })
    assert_equal 2, android.size
    assert_includes android.first, "ext/libheld.so needs libc.so.6 and libxml2.so.2, which neither Android"
    assert_includes android.last, "ext/libheld.so needs libSDL3.so, which neither Android"
    assert_includes android.last, "android { host-libraries \"libSDL3.so\" }"
  end

  def test_the_visual_c_runtime_is_one_refusal_for_a_file_and_not_mixed_with_other_dlls
    dll = Binaries.pe(needed: %w[KERNEL32.dll MSVCP140.dll VCRUNTIME140.dll libgmp-10.dll])
    found = problems("windows", { "vendor/libui.x64.dll" => dll })
    assert_equal 2, found.size
    assert_includes found.first, "vendor/libui.x64.dll needs MSVCP140.dll and VCRUNTIME140.dll, of Microsoft's Visual C++ runtime"
    assert_includes found.last, "vendor/libui.x64.dll needs libgmp-10.dll, which neither windows"
  end

  # A library the project lists as its gems' to load from the Linux
  # distribution may be needed, on glibc's Linux and musl's,
  # and every other still keeps a gem from shipping.
  def test_a_library_the_project_lists_as_the_distributions_may_be_needed
    files = {
      "lib/ext.so" => Binaries.elf(needed: %w[libc.so.6 libxml2.so.2]),
      "lib/other.so" => Binaries.elf(needed: %w[libreadline.so.8 libc.so.6]),
    }
    { "linux" => %w[libxml2.so.2], "linux-musl" => %w[libxml2.so.2 libc.so.6] }.each do |os, system|
      linkage = Fledge::Linkage.new(os:, system:)
      found = judge(linkage, "linked 1.0.0", files)

      assert_equal 1, found.size, os
      assert_includes found.first, "lib/other.so needs libreadline.so.8", os
      assert_includes found.first, "linux { system-libraries \"libreadline.so.8\" }", os
      assert_empty linkage.unused, os
    end
  end

  # On musl's Linux, a file that needs glibc's own libraries was built
  # for glibc's, as onnxruntime 0.11.9-x86_64-linux's library is, which
  # RubyGems installs on musl when a gem publishes no build for it. No
  # musl computer has glibc, so the refusal, once for the file, names
  # what a developer there can do instead, and not linux:
  # system_libraries; another library the file needs is no matter then.
  def test_a_file_built_for_glibc_is_refused_on_musl_with_advice_for_musl
    found = problems("linux-musl", {
      "lib/libonnx.so" => Binaries.elf(needed: %w[libcrypt.so.2 libm.so.6 libc.so.6 ld-linux-x86-64.so.2]),
      "lib/plain.so" => Binaries.elf(needed: %w[libc.so]),
    })

    assert_equal [
      "linked 1.0.0's lib/libonnx.so needs libm.so.6, of glibc, so it was built for Linux with glibc, and could not load on " \
        "Linux with musl, which has no glibc. Use a build of the gem for musl Linux, or, if the gem's source compiles here, " \
        "have Bundler install the gem from its source, with force_ruby_platform: true on its line in the Gemfile.",
    ], found
  end

  # Each pattern takes a library by its whole name: glibc's loader has a
  # name for each architecture and version, and a name that only starts or
  # ends like one of glibc's libraries is not one of them.
  def test_glibc_is_each_of_its_libraries_and_loaders_by_their_whole_names
    %w[libc.so.6 libm.so.6 ld-linux-x86-64.so.2 ld-linux-aarch64.so.1].each do |library|
      assert_match Fledge::Linkage::GLIBC, library
    end
    %w[xlibc.so.6 libm.so.60 ld-linux-x86-64.so.2x ld-linux-x86-64.so.x].each do |library|
      refute_match Fledge::Linkage::GLIBC, library
    end
  end

  # musl Linux provides its C library and zlib, and its loader for either
  # architecture, by their whole names.
  def test_musl_provides_its_own_libraries_by_their_whole_names
    patterns = Fledge::Linkage::System::LIBRARIES.fetch("linux-musl")
    provided = -> (library) { patterns.any? { |pattern| pattern.match?(library) } }

    assert_equal [true] * 4, %w[libc.so libc.musl-x86_64.so.1 libz.so.1 ld-musl-aarch64.so.1].map(&provided)
    assert_equal [false] * 4, %w[xlibc.so xlibz.so.1 xld-musl-x86_64.so.1 ld-musl-x86_64.so.1.0].map(&provided)
  end

  # A library listed that no gem's compiled file needs from the system,
  # because none needs it, or every distribution, the runtime, or the gem
  # already provides it, is refused, so the list says only what is true
  # and a .deb depends on nothing more.
  def test_a_listed_library_no_gem_needs_from_the_system_is_refused
    linkage = Fledge::Linkage.new(os: "linux", provided: ["libcrypt.so.2"], system: %w[libxml2.so.2 libc.so.6 libcrypt.so.2 libown.so libgtk-3.so.0])
    assert_empty judge(linkage, "linked 1.0.0", {
      "lib/ext.so" => Binaries.elf(needed: %w[libc.so.6 libcrypt.so.2 libxml2.so.2 libown.so]),
      "lib/libown.so" => Binaries.elf(needed: ["libm.so.6"]),
    })
    assert_empty judge(linkage, "plain 1.0.0", { "lib/plain.rb" => "" })

    assert_equal %w[libc.so.6 libcrypt.so.2 libown.so libgtk-3.so.0].map { |library|
      "fledge.kdl's linux system-libraries lists #{library}, which none of the gems' compiled files needs beyond what every " \
        "Linux distribution, Fledge's runtime, and the gems themselves provide. Remove it."
    }, linkage.unused
  end

  # On Android a library may need one the project lists as its host's,
  # which the host's own Gradle dependencies add to the APK where no
  # check of Fledge's reads it; one it could list, a name Android's
  # installer extracts, is named with the key (glibc's libc.so.6 is not,
  # test_an_android_library_may_need_only_what_android_offers_every_app_and_the_app_carries),
  # and one listed that nothing needs is refused.
  def test_an_android_library_may_need_one_the_project_lists_as_its_hosts
    files = { "lib/ext.so" => Binaries.elf(needed: %w[libc.so libSDL3.so]) }
    unlisted = Fledge::Linkage.new(os: "android")
    assert_equal [
      "linked 1.0.0's lib/ext.so needs libSDL3.so, which neither Android, nor Fledge's runtime, nor the app's own native libraries " \
        "provide, so the app could not load it on a phone. Build the gem so that it carries the library, or links it statically, " \
        "or, when the app's host adds it through its own Gradle dependencies, list it in fledge.kdl as android { host-libraries \"libSDL3.so\" }.",
    ], judge(unlisted, "linked 1.0.0", files)

    linkage = Fledge::Linkage.new(os: "android", system: %w[libSDL3.so libunused.so])
    assert_empty judge(linkage, "linked 1.0.0", files)
    assert_equal [
      "fledge.kdl's android host-libraries lists libunused.so, which none of the app's native libraries, nor the gems' compiled " \
        "files, needs beyond what Android, Fledge's runtime, and the app's own native libraries provide. Remove it.",
    ], linkage.unused
  end

  def test_a_dylib_no_one_ships_keeps_a_gem_from_shipping_on_macos
    macos = problems("darwin", {
"lib/ext.bundle" => Binaries.macho(needed: [
  "/usr/lib/libSystem.B.dylib",
  "/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation",
  "@loader_path/../ports/libpq.5.dylib",
  "/opt/homebrew/opt/libxml2/lib/libxml2.2.dylib",
]),
"ports/libpq.5.dylib" => Binaries.macho(needed: ["/usr/lib/libz.1.dylib"]),
})
    assert_equal 1, macos.size
    assert_includes macos.first, "needs /opt/homebrew/opt/libxml2/lib/libxml2.2.dylib, which neither darwin"
  end

  # On macOS the refusal names the setting that carries the library from
  # this computer, by its file name, as the Linux refusal names
  # system_libraries; a library the project lists there is no gem's
  # problem, by whatever path or run path the file names it, since
  # Fledge::ShippedLibraries finds and places it.
  def test_a_mac_app_may_carry_a_dylib_the_project_lists
    files = { "lib/ext.bundle" => Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib @rpath/libffi.dylib]) }
    refused = judge(Fledge::Linkage.new(os: "darwin"), "linked 1.0.0", files)
    assert_equal [
"linked 1.0.0's lib/ext.bundle needs @rpath/libffi.dylib, which neither darwin, nor Fledge's runtime, nor the gem " \
  "itself, nor a gem it depends on provides, so the app could not load it on another computer. Build the gem so that it carries the library, " \
  "depends (add_dependency in its gemspec) on a gem that carries it, or links it statically, or, if you may distribute it, list it in fledge.kdl as accept-additional-license-obligations { libraries \"libffi.dylib\" } " \
  "to have the app ship it from this computer.",
], refused

    assert_empty judge(Fledge::Linkage.new(os: "darwin", shipped: ["libffi.dylib"]), "linked 1.0.0", files)
    assert_equal 1, judge(Fledge::Linkage.new(os: "darwin", shipped: ["libother.dylib"]), "linked 1.0.0", files).size
  end

  def test_a_dll_no_one_ships_keeps_a_gem_from_shipping_on_windows
    windows = problems("windows", {
"lib/ext.so" => Binaries.pe(needed: %w[
  x64-ucrt-ruby400.dll
  KERNEL32.dll
  api-ms-win-crt-heap-l1-1-0.dll
  libxml2-16.dll
]),
}, provided: ["x64-ucrt-ruby400.dll"])
    assert_equal 1, windows.size
    assert_includes windows.first, "needs libxml2-16.dll"
  end

  # A game's engine, its window and input library, and its audio library
  # link DLLs that are in System32 on every Windows a Fledge app runs on,
  # x64 and ARM64, as a 2D game gem's precompiled Windows build links
  # them: the Desktop Window Manager's, the input method editor's, the
  # device installer's, the multimedia scheduler's, and Direct3D's,
  # DirectInput's, DirectSound's, and the HID class driver's.
  def test_the_dlls_every_windows_has_for_windows_input_and_sound_need_no_shipping
    windows = problems("windows", {
"lib/game/native.so" => Binaries.pe(needed: %w[
  x64-ucrt-ruby400.dll
  dwmapi.dll
  IMM32.dll
  SETUPAPI.dll
  cfgmgr32.dll
  HID.dll
  d3d9.dll
  d3d11.dll
  dxgi.dll
  DINPUT8.dll
  DSOUND.dll
  OpenAL32.dll
]),
"lib/game/libraries/OpenAL32.dll" => Binaries.pe(needed: %w[KERNEL32.dll AVRT.dll ole32.dll WINMM.dll]),
}, provided: ["x64-ucrt-ruby400.dll"])
    assert_empty windows
  end

  # opengl32.dll and glu32.dll are in System32 on x64 Windows, and
  # (tasks/windows_dlls.rb's ARM64_ADDITIONS) on Windows 11 for ARM64,
  # as ARM64X DLLs that a native ARM64 process loads: an ARM64 DLL of a
  # gem, fxruby's, that needs them needs nothing shipped.
  def test_an_arm64_dll_needs_no_shipping_for_opengl
    dll = Binaries.pe(needed: %w[KERNEL32.dll opengl32.dll glu32.dll], cpu: "aarch64")
    linkage = Fledge::Linkage.new(os: "windows-arm64", cpu: "aarch64")
    assert_empty judge(linkage, "linked 1.0.0", { "lib/ext.so" => dll })
    assert_includes Fledge::Linkage::System::DLLS.fetch("windows"), "opengl32.dll"
    assert_includes Fledge::Linkage::System::DLLS.fetch("windows"), "glu32.dll"
  end

  # LibUI's DLL, built with Visual Studio, draws with Direct2D and
  # DirectWrite, which are parts of Windows, and links Microsoft's
  # Visual C++ runtime, which is not: a computer has it only once
  # something installed the Visual C++ Redistributable. Both x64 and
  # ARM64 Windows have the first.
  def test_windows_provides_its_own_components_but_not_the_visual_c_runtime
    dll = Binaries.pe(needed: %w[d2d1.dll DWrite.dll msvcrt.dll WINDOWSCODECS.dll MSVCP140.dll VCRUNTIME140.dll VCRUNTIME140_1.dll])
    %w[windows windows-arm64].each do |os|
      unprovided = problems(os, { "vendor/libui.x64.dll" => dll }).map { |problem| problem[/needs (\S+),/, 1] }
      assert_equal ["MSVCP140.dll"], unprovided, os
    end
  end

  # An app's developer cannot rebuild someone else's gem, so the refusal
  # says what the DLL is and names the two ways fledge.kdl ships it, and
  # the build of the gem that needs neither.
  def test_the_refusal_names_the_visual_c_runtime_and_the_key_that_ships_it
    dll = Binaries.pe(needed: %w[d2d1.dll DWrite.dll msvcrt.dll WINDOWSCODECS.dll MSVCP140.dll VCRUNTIME140.dll VCRUNTIME140_1.dll])
    found = problems("windows", { "vendor/libui.x64.dll" => dll })
    assert_equal 1, found.size
    assert_equal "linked 1.0.0's vendor/libui.x64.dll needs MSVCP140.dll, VCRUNTIME140.dll, and VCRUNTIME140_1.dll, of Microsoft's Visual C++ runtime, which neither " \
      "Windows, nor Fledge's runtime, nor the gem itself, nor a gem it depends on provides, so the app could not load them on a computer without the Visual C++ Redistributable. Write " \
      "accept-additional-license-obligations { visual-c-runtime } in fledge.kdl to copy the runtime from this computer into the app, under the " \
      "Microsoft Software License Terms for licensed Visual Studio users, which are yours to read and comply with, or windows { visual-c-runtime central } if every computer the " \
      "app goes to has the Redistributable; or use a build of the gem that links the runtime statically (/MT). " \
      "Or have the gem depend (add_dependency in its gemspec) on a gem that carries them.",
      found.first
  end

  # With either way chosen the runtime's DLLs are no gem's problem: the
  # check names them, once each, for the app to carry or the computer to
  # have, and still refuses any other DLL nothing provides.
  def test_a_chosen_visual_c_runtime_is_named_rather_than_refused
    %w[local central].each do |choice|
      linkage = Fledge::Linkage.new(os: "windows", provided: ["x64-ucrt-ruby400.dll"], visual_c_runtime: choice)
      found = judge(linkage, "linked 1.0.0", {
        "vendor/libui.x64.dll" => Binaries.pe(needed: %w[d2d1.dll DWrite.dll msvcrt.dll WINDOWSCODECS.dll MSVCP140.dll VCRUNTIME140.dll VCRUNTIME140_1.dll]),
        "vendor/other.dll" => Binaries.pe(needed: %w[MSVCP140.dll KERNEL32.dll]),
        "lib/ext.so" => Binaries.pe(needed: %w[x64-ucrt-ruby400.dll KERNEL32.dll api-ms-win-crt-heap-l1-1-0.dll libxml2-16.dll]),
      })
      assert_equal [], found.grep(/Visual C\+\+/), choice
      assert_equal 1, found.grep(/libxml2-16\.dll/).size, choice
      assert_equal %w[MSVCP140.dll VCRUNTIME140.dll VCRUNTIME140_1.dll], linkage.visual_c_libraries, choice
    end
  end

  # GCC's C++ runtime is nowhere on a computer without MSYS2, so a file
  # that imports its DLLs is refused, with the DLLs and what its gem's
  # developer can do: a gem that arrived compiled can be compiled from its
  # source, and one that Fledge compiled, whose link found the DLLs before
  # the static libraries, can be linked otherwise. A DLL of the same name
  # that the gem carries is its own.
  def test_gccs_cxx_runtime_is_refused_with_the_way_that_ships_the_gem
    needs = { "lib/native.so" => Binaries.pe(needed: %w[libstdc++-6.dll libwinpthread-1.dll KERNEL32.dll]) }
    linkage = Fledge::Linkage.new(os: "windows")
    need = "census 1.0.0's lib/native.so needs libstdc++-6.dll and libwinpthread-1.dll, of GCC's C++ runtime, which MSYS2 has and neither " \
      "Windows, nor Fledge's runtime, nor the gem itself, nor a gem it depends on provides, so the app could not load them on another computer. "

    assert_equal [
"#{need}The gem arrived compiled: have fledge build compile it from its source, which links GCC's runtime into it, with " \
  "force_ruby_platform: true on its line in the Gemfile. Or have the gem depend (add_dependency in its gemspec) on a gem that carries them.",
], judge(linkage, "census 1.0.0", needs)
    assert_equal [
"#{need}fledge build puts GCC's static libraries in the folder where a build that mkmf writes looks first, " \
  "RbConfig::CONFIG[\"libdir\"], and this gem's build doesn't look there: have its link search that folder, or link GCC's runtime " \
  "statically. Or have the gem depend (add_dependency in its gemspec) on a gem that carries them.",
], judge(linkage, "census 1.0.0", needs, compiled: true)
    carried = %w[libstdc++-6.dll libwinpthread-1.dll].to_h { |name| ["lib/#{name}", Binaries.pe(needed: %w[KERNEL32.dll])] }
    assert_empty judge(linkage, "census 1.0.0", needs.merge(carried))
  end

  # A dependency's DLL doesn't count for a program, so declaring one would
  # change nothing.
  def test_the_refusal_of_a_cxx_runtime_that_a_program_needs_tells_of_no_dependency
    linkage = Fledge::Linkage.new(os: "windows")
    read = linkage.read("census 1.0.0", { "bin/census.exe" => Binaries.pe(needed: %w[libgmp-10.dll KERNEL32.dll], program: "console") })
    found = [%w[MSVCP140.dll], %w[libstdc++-6.dll]].flat_map do |needed|
      linkage.problems(read.with(files: read.files.transform_values { |binary| binary.with(needed:) }))
    end

    assert_equal 2, found.size
    found.each do |refusal|
      assert_includes refusal, "nor the gem itself provides, so"
      refute_includes refusal, "add_dependency"
    end
  end

  # An Android app's native library may need the NDK's public libraries
  # for the API level the runtime is built for, Ruby's libruby.so,
  # Fledge's libfledgeruby.so, and the libraries the app carries beside it; a
  # library of a desktop's Linux, such as glibc's libc.so.6, or one
  # nothing carries, keeps it from shipping, and Android has no
  # distribution to list one from.
  def test_an_android_library_may_need_only_what_android_offers_every_app_and_the_app_carries
    assert_empty problems("android", {
      "ext/x86_64-linux/libheld.so" => Binaries.elf(needed: %w[liblog.so libz.so libdl.so libm.so libc.so]),
      "ext/x86_64-linux/libown.so" => Binaries.elf(needed: %w[libc.so]),
    })
    android = problems("android", {
      "ext/x86_64-linux/libheld.so" => Binaries.elf(needed: %w[libc.so.6 libcrypt.so.2 libxml2.so.2 libown.so]),
    }, provided: %w[libruby.so libfledgeruby.so libcrypt.so.2 libown.so])
    assert_equal [
      "linked 1.0.0's ext/x86_64-linux/libheld.so needs libc.so.6 and libxml2.so.2, which neither Android, nor Fledge's runtime, " \
        "nor the app's own native libraries provide, so the app could not load them on a phone. Build the gem so that it carries " \
        "the libraries, or links them statically.",
    ], android
  end

  # raylib-bindings carries libraylib as lib/libraylib.x86_64.so, whose
  # SONAME is libraylib.so.600, and its raygui and physac libraries need
  # libraylib.so.600, a name no file of the gem has. The gem loads
  # libraylib first, by its path, and glibc's loader then gives a later
  # need of that name the library already loaded under it (_dl_map_object
  # in glibc 2.39's elf/dl-load.c): the gem runs, and is not refused.
  # Without the library that names itself so, the need is refused, and
  # on musl's Linux, whose loader goes by the file's name, too (there the files' libc.so.6 is listed as the distribution's, so that
  # they are not refused for being built for glibc instead).
  def test_a_library_the_gem_carries_under_another_file_name_answers_to_its_soname_on_linux
    raygui = Binaries.elf(needed: %w[libraylib.so.600 libc.so.6])

    assert_empty problems("linux", {
      "lib/libraylib.x86_64.so" => Binaries.elf(needed: %w[libc.so.6], soname: "libraylib.so.600"),
      "lib/raygui.x86_64.so" => raygui,
    })
    assert_equal 1, problems("linux", { "lib/raygui.x86_64.so" => raygui }).size
    musl = judge(Fledge::Linkage.new(os: "linux-musl", system: %w[libc.so.6]), "linked 1.0.0", {
      "lib/libraylib.x86_64.so" => Binaries.elf(needed: %w[libc.so.6], soname: "libraylib.so.600"),
      "lib/raygui.x86_64.so" => raygui,
    })
    assert(musl.any? { |problem| problem.include?("lib/raygui.x86_64.so needs libraylib.so.600") }, musl.join("\n"))
  end

  # On macOS, dyld gives a need of @rpath/NAME an image already loaded
  # whose install name is that, before it searches any run path
  # (Loader::getLoader in dyld-1378's Loader.cpp), as raylib-bindings'
  # raygui.arm64.dylib finds libraylib.arm64.dylib, whose install name is
  # @rpath/libraylib.600.dylib. dyld does so for @rpath alone: a need of
  # @loader_path/NAME is looked for as a file, which the gem does not
  # have, whatever the install name of the copy it does have.
  def test_a_dylib_the_gem_carries_under_another_file_name_answers_to_its_rpath_install_name_on_macos
    assert_empty problems("darwin", {
      "lib/libraylib.arm64.dylib" => Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib], install_name: "@rpath/libraylib.600.dylib"),
      "lib/raygui.arm64.dylib" => Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib @rpath/libraylib.600.dylib]),
    })

    refused = problems("darwin", {
      "lib/libraylib.arm64.dylib" => Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib], install_name: "@loader_path/libraylib.600.dylib"),
      "lib/raygui.arm64.dylib" => Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib @loader_path/libraylib.600.dylib]),
    })
    assert_equal 1, refused.size
    assert_includes refused.first, "lib/raygui.arm64.dylib needs @loader_path/libraylib.600.dylib, which neither darwin"
  end

  # Whoever forgot a dependency learns of it, for each library that one could
  # have given: on macOS, one that the file needs by an @rpath/ name.
  def test_only_a_dylib_needed_by_an_rpath_name_is_told_as_one_a_dependency_could_have_carried
    linkage = Fledge::Linkage.new(os: "darwin")
    read = linkage.read("linked 1.0.0", { "lib/ext.bundle" => Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib @rpath/libffi.dylib]) })
    gem = read.with(files: read.files.transform_values { |binary| binary.with(needed: %w[/opt/lib/libxml2.2.dylib @rpath/libffi.dylib @rpath/libpq.5.dylib]) })

    alone, borrowable = linkage.problems(gem)
    assert_includes alone, "needs /opt/lib/libxml2.2.dylib, which neither darwin, nor Fledge's runtime, nor the gem itself provides, so the app " \
      "could not load it on another computer. Build the gem so that it carries the library, or links it statically, or,"
    assert_includes borrowable, "needs @rpath/libffi.dylib and @rpath/libpq.5.dylib, which neither darwin, nor Fledge's runtime, nor the gem itself, " \
      "nor a gem it depends on provides, so the app could not load them on another computer. Build the gem so that it carries the libraries, " \
      "depends (add_dependency in its gemspec) on a gem that carries them, or links them statically, or,"
  end

  # When a gem's Ruby requires the gems it depends on before its extension,
  # as Ferro's does, their libraries are in the process by then, and glibc's
  # loader and dyld give a need the library loaded under its name. Nothing
  # checks that order.
  def test_a_library_that_a_dependency_carries_answers_to_its_name_on_glibc_and_macos
    elf = { "lib/raygui.so" => Binaries.elf(needed: %w[libraylib.so.600 libc.so.6]) }
    raylib_elf = { "lib/libraylib.so" => Binaries.elf(needed: %w[libc.so.6], soname: "libraylib.so.600") }

    assert_empty beside_dependency("linux", elf, raylib_elf)
    assert_empty beside_dependency("darwin", raygui_macho("@rpath"), raylib_macho("@rpath"))
    assert_equal 1, beside_dependency("darwin", raygui_macho("@loader_path"), raylib_macho("@loader_path")).size
  end

  # musl's loader goes by the name of the file that it found a loaded library
  # in, and never reads a SONAME. A gem passes without a warning, as on glibc.
  def test_a_library_that_a_dependency_carries_answers_to_its_file_name_on_musl
    needing = { "lib/raygui.so" => Binaries.elf(needed: %w[libraylib.so.600 libc.musl-x86_64.so.1]) }
    library = Binaries.elf(needed: %w[libc.musl-x86_64.so.1], soname: "libray.so")
    linkage = Fledge::Linkage.new(os: "linux-musl", system: %w[libraylib.so.600])
    raylib = linkage.read("raylib 1.0.0", { "lib/libraylib.so.600" => library })

    assert_empty linkage.problems(linkage.read("raygui 1.0.0", needing), [raylib]) + linkage.warnings
    assert_includes linkage.unused.join, "lists libraylib.so.600, which none of the gems' compiled files needs"
    %w[libray.so LIBRAYLIB.SO.600].each do |name|
      refused = beside_dependency("linux-musl", needing, { "lib/#{name}" => library })
      assert_equal 1, refused.size, name
      assert_includes refused.first, "lib/raygui.so needs libraylib.so.600, which neither linux-musl", name
    end
  end

  def test_a_dependencys_library_for_another_processor_answers_no_need_on_musl
    needing = { "lib/raygui.so" => Binaries.elf(needed: %w[libraylib.so.600 libc.musl-x86_64.so.1]) }
    arm = { "lib/libraylib.so.600" => Binaries.elf(needed: %w[libc.so.6], soname: "libraylib.so.600", cpu: "aarch64") }

    assert_equal 1, beside_dependency("linux-musl", needing, arm, cpu: "x86_64").size
  end

  # Windows also gives a need the DLL already loaded under its file name, in
  # any case, but looks in no other gem's folder to load it, so the build
  # says so, once however many files and gems need the DLL.
  def test_a_dll_that_a_dependency_carries_is_one_warning_and_no_problem
    x64 = [Binaries.pe(needed: %w[libgmp-10.dll KERNEL32.dll]), Binaries.pe(needed: %w[KERNEL32.dll])]
    arm64 = [Binaries.pe(needed: %w[KERNEL32.dll libxml2-16.dll], cpu: "aarch64"), Binaries.pe(needed: %w[KERNEL32.dll opengl32.dll glu32.dll], cpu: "aarch64")]

    { ["windows", "libgmp-10.dll"] => x64, ["windows-arm64", "libxml2-16.dll"] => arm64 }.each do |(os, dll), (needing, library)|
      linkage = Fledge::Linkage.new(os:)
      carrier = linkage.read("carrier 1.0.0", { "lib/#{dll.upcase}" => library }, name: "carrier")
      %w[first second].each do |gem|
        assert_empty linkage.problems(linkage.read("#{gem} 1.0.0", { "lib/a.so" => needing, "lib/b.so" => needing }), [carrier]), os
      end
      assert_equal [
"The app's gems need this DLL, which Windows finds only once Ruby code has loaded it: #{dll.upcase} of carrier. Some gems load their DLLs " \
  "themselves, and Fledge can't tell whether these do. To find out, start the app on Windows and have it require all its gems. If it stops " \
  "with a LoadError that says \"126: The specified module could not be found.\", a DLL wasn't loaded in time. Otherwise you have nothing to " \
  "do. To load a DLL in time, see https://github.com/setdef/Fledge/blob/trunk/docs/how-to/native-gems.md#windows-the-dlls-that-a-gems-extension-needs",
], linkage.warnings, os
    end
  end

  # Whoever loads the DLLs needs every one, in an order that works: those
  # that the gem carries itself, and those that a dependency's DLL needs of
  # its own gem, though that gem borrows none. A gem that needs only its own
  # may load them itself, which Fledge can't tell, so they go unsaid.
  def test_the_warning_lists_every_dll_that_has_to_be_loaded_each_after_those_it_needs
    linkage = Fledge::Linkage.new(os: "windows", provided: %w[x64-ucrt-ruby400.dll])
    plain = Binaries.pe(needed: %w[KERNEL32.dll])
    needing_gmp = Binaries.pe(needed: %w[libgmp-10.dll KERNEL32.dll])
    tally = linkage.read("tally 1.0.0", { "lib/libgmp-10.dll" => plain, "lib/libxml2-16.dll" => needing_gmp }, name: "tally")
    census = linkage.read("census 1.0.0", {
"lib/census.so" => Binaries.pe(needed: %w[x64-ucrt-ruby400.dll KERNEL32.dll api-ms-win-crt-heap-l1-1-0.dll libxml2-16.dll]),
"lib/households.so" => Binaries.pe(needed: %w[MSVCP140.dll KERNEL32.dll]),
"lib/MSVCP140.dll" => plain,
"lib/unneeded.dll" => plain,
}, name: "census")
    alone = linkage.read("alone 1.0.0", { "lib/alone.so" => needing_gmp, "lib/libgmp-10.dll" => plain }, name: "alone")

    assert_empty [[alone], [census, [tally]], [tally]].flat_map { |gem, dependencies = []| linkage.problems(gem, dependencies) }
    assert_equal ["libgmp-10.dll of tally, libxml2-16.dll of tally, MSVCP140.dll of census"],
      linkage.warnings.map { |warning| warning[LISTED, 1] }
  end

  # Ruby loads a gem's extension by its path as that gem is required, so
  # requiring the gem is enough, and what that extension needs of its own gem
  # is for the gem to load. A DLL that Ruby can't load so is listed, whatever
  # its file is called: one without the function that starts an extension, and
  # one that isn't called .so.
  def test_the_extension_of_a_dependency_needs_no_loading
    needing_core = { "lib/ext.so" => Binaries.pe(needed: %w[core.so KERNEL32.dll]) }
    core = { "lib/core.so" => Binaries.pe(needed: %w[libxml2-16.dll KERNEL32.dll], exports: %w[Init_core]), "lib/libxml2-16.dll" => Binaries.pe(needed: %w[KERNEL32.dll]) }

    assert_equal [0, 0], outcome(needing_core, core)
    assert_equal [0, 1], outcome(needing_core, core.merge("lib/core.so" => Binaries.pe(needed: %w[KERNEL32.dll])))
    assert_equal [0, 1], outcome({ "lib/ext.so" => Binaries.pe(needed: %w[core.dll KERNEL32.dll]) }, core.transform_keys { |path| path.sub("core.so", "core.dll") })
  end

  # The warning leaves the dependency's extension out of the DLLs to load, and
  # what only that extension needs, whether the gem's file needs it or another
  # of the dependency's DLLs does.
  def test_the_warning_of_another_dll_leaves_out_the_extension_of_a_dependency
    plain = Binaries.pe(needed: %w[KERNEL32.dll])
    core = { "lib/core.so" => Binaries.pe(needed: %w[libxml2-16.dll KERNEL32.dll], exports: %w[Init_core]), "lib/libxml2-16.dll" => plain }
    needing_both = { "lib/ext.so" => Binaries.pe(needed: %w[core.so libgmp-10.dll KERNEL32.dll]) }
    needing_gmp = { "lib/ext.so" => Binaries.pe(needed: %w[libgmp-10.dll KERNEL32.dll]) }

    assert_equal ["libgmp-10.dll of carrier"], listed(needing_both, core.merge("lib/libgmp-10.dll" => plain))
    assert_equal ["libgmp-10.dll of carrier"], listed(needing_gmp, core.merge("lib/libgmp-10.dll" => Binaries.pe(needed: %w[core.so KERNEL32.dll])))
    assert_equal ["libxml2-16.dll of ext, core.so of ext, libgmp-10.dll of carrier"], listed(needing_both.merge(core), { "lib/libgmp-10.dll" => plain })
  end

  # Two DLLs that need each other are both listed, though no order of them
  # works.
  def test_dlls_that_need_each_other_are_listed_once
    linkage = Fledge::Linkage.new(os: "windows")
    circle = { "lib/libgmp-10.dll" => Binaries.pe(needed: %w[KERNEL32.dll libxml2-16.dll libgmp-10.dll]), "lib/libxml2-16.dll" => Binaries.pe(needed: %w[libgmp-10.dll KERNEL32.dll]) }
    carrier = linkage.read("carrier 1.0.0", circle, name: "carrier")
    needing = linkage.read("ext 1.0.0", { "lib/ext.so" => Binaries.pe(needed: %w[libgmp-10.dll KERNEL32.dll]) }, name: "ext")

    assert_empty linkage.problems(carrier) + linkage.problems(needing, [carrier])
    assert_equal %w[libgmp-10.dll libxml2-16.dll], linkage.warnings.flat_map { |warning| warning.scan(/(\S+) of carrier/).flatten }.sort
  end

  # What the gem, the runtime, or the project's visual-c-runtime gives the
  # app needs no warning, and what no dependency carries is still refused.
  def test_a_dll_is_taken_from_a_dependency_only_when_nothing_else_gives_it
    needing = { "lib/ext.so" => Binaries.pe(needed: %w[libgmp-10.dll KERNEL32.dll]) }
    dll = Binaries.pe(needed: %w[KERNEL32.dll])
    visual_c = { "lib/ext.so" => Binaries.pe(needed: %w[MSVCP140.dll KERNEL32.dll]) }

    assert_equal [0, 0], outcome(needing.merge("lib/libgmp-10.dll" => dll), { "lib/libgmp-10.dll" => dll })
    assert_equal [0, 0], outcome(needing, { "lib/libgmp-10.dll" => dll }, provided: %w[libgmp-10.dll])
    assert_equal [0, 0], outcome(visual_c, { "lib/msvcp140.dll" => dll }, visual_c_runtime: "central")
    assert_equal [0, 1], outcome(visual_c, { "lib/msvcp140.dll" => dll })
    assert_equal [1, 0], outcome(needing, { "lib/other.dll" => dll })
  end

  # A gem compiled for several Rubies can have a DLL of one name for each.
  # The app's Ruby can't load another's, whether it's of Microsoft's C++
  # runtime, GCC's, or a gem's.
  def test_a_dependencys_dll_for_another_ruby_gives_a_gem_nothing
    other = Binaries.pe(needed: %w[x64-ucrt-ruby340.dll libother.dll])
    dll = Binaries.pe(needed: %w[KERNEL32.dll])
    {
      "libgmp-10.dll" => %w[libgmp-10.dll KERNEL32.dll],
      "msvcp140.dll" => %w[MSVCP140.dll KERNEL32.dll],
      "libstdc++-6.dll" => %w[libstdc++-6.dll libwinpthread-1.dll KERNEL32.dll],
    }.each do |name, needed|
      needing = { "lib/ext.so" => Binaries.pe(needed:) }
      threads = { "lib/libwinpthread-1.dll" => dll }

      # A DLL that no dependency has at all is refused apart from it.
      refusals = needed.include?("libwinpthread-1.dll") ? 2 : 1
      assert_equal [refusals, 0], outcome(needing, { "lib/3.4/#{name}" => other }), name
      assert_equal [0, 1], outcome(needing, { "lib/3.4/#{name}" => other, "lib/4.0/#{name}" => dll }.merge(threads)), name
    end
  end

  # A gem's copy for another Ruby doesn't stand in for the one that a
  # dependency carries for the app's, which has to be loaded first. Where
  # the gem's is the only copy, the app could never load it, whether it's
  # of Microsoft's C++ runtime, GCC's, or the gem's, unless something else
  # gives the app one.
  def test_a_gems_own_dll_for_another_ruby_gives_it_nothing
    other = Binaries.pe(needed: %w[x64-ucrt-ruby340.dll libother.dll])
    dll = Binaries.pe(needed: %w[KERNEL32.dll])
    own = { "lib/ext.so" => Binaries.pe(needed: %w[libgmp-10.dll KERNEL32.dll]), "lib/3.4/libgmp-10.dll" => other }
    visual_c = { "lib/ext.so" => Binaries.pe(needed: %w[MSVCP140.dll KERNEL32.dll]), "lib/3.4/msvcp140.dll" => other }

    assert_equal [1, 0], outcome(own, {})
    assert_equal [0, 1], outcome(own, { "lib/libgmp-10.dll" => dll })
    assert_equal [0, 0], outcome(own, {}, provided: %w[libgmp-10.dll])
    assert_equal [0, 0], outcome(own.merge("lib/4.1/libgmp-10.dll" => dll), {})
    assert_equal [1, 0], outcome(visual_c, {})
    assert_equal [0, 0], outcome(visual_c, {}, visual_c_runtime: "local")
  end

  # A gem compiled for several Rubies may have a file that needs another
  # Ruby's DLL only through a DLL of the gem's. The app loads the file of that
  # name that is for its Ruby, if one is.
  def test_a_file_that_needs_another_ruby_through_a_dll_of_its_gem_is_not_judged
    other = Binaries.pe(needed: %w[x64-ucrt-ruby340.dll libother.dll])
    needing = Binaries.pe(needed: %w[libgmp-10.dll KERNEL32.dll])
    plain = Binaries.pe(needed: %w[KERNEL32.dll])
    through = { "lib/3.4/ext.so" => needing, "lib/3.4/libgmp-10.dll" => other }
    further = {
      "lib/3.4/ext.so" => needing,
      "lib/3.4/libgmp-10.dll" => Binaries.pe(needed: %w[KERNEL32.dll libxml2-16.dll libgmp-10.dll]),
      "lib/3.4/libxml2-16.dll" => other,
    }

    assert_equal [0, 0], outcome(through.merge("lib/4.0/ext.so" => plain), {})
    assert_equal [0, 0], outcome(further.merge("lib/4.0/ext.so" => needing, "lib/4.0/libgmp-10.dll" => plain), {})
    assert_equal [2, 0], outcome(through.merge("lib/4.0/ext.so" => needing), {})
  end

  # A git or path gem's copy for another Ruby gives its files nothing, so a
  # copy for the app's Ruby elsewhere in the folder is the one they load.
  # What another Ruby's file needs is never looked for there, unless the
  # folder has that Ruby's DLL too.
  def test_a_dll_beside_the_gems_files_is_taken_when_the_gems_own_is_for_another_ruby
    other = Binaries.pe(needed: %w[x64-ucrt-ruby340.dll libother.dll])
    dll = -> { Binaries.pe(needed: %w[KERNEL32.dll]) }
    taken = lambda do |files, beside|
      linkage = Fledge::Linkage.new(os: "windows")
      gem = linkage.read("linked 1.0.0", files, beside:)
      [linkage.problems(gem).size, gem.libraries]
    end
    needing = { "lib/ext.so" => Binaries.pe(needed: %w[libgmp-10.dll KERNEL32.dll]), "lib/3.4/libgmp-10.dll" => other }

    assert_equal [0, %w[tmp/libgmp-10.dll]], taken.call(needing, { "tmp/libgmp-10.dll" => dll })
    assert_equal [0, []], taken.call({ "lib/3.4/ext.so" => other }, { "tmp/libother.dll" => dll })
    assert_equal [0, %w[tmp/libother.dll tmp/x64-ucrt-ruby340.dll]],
      taken.call({ "lib/3.4/ext.so" => other }, { "tmp/libother.dll" => dll, "tmp/x64-ucrt-ruby340.dll" => dll })
  end

  # The DLLs that each warning lists for a gem +ext+ of +files+ that depends on
  # a gem +carrier+ of +carried+.
  def listed(files, carried)
    linkage = Fledge::Linkage.new(os: "windows")
    assert_empty linkage.problems(linkage.read("ext 1.0.0", files, name: "ext"), [linkage.read("carrier 1.0.0", carried, name: "carrier")])
    linkage.warnings.map { |warning| warning[LISTED, 1] }
  end

  # How many problems and warnings a gem of +files+ that depends on one of
  # +carried+ has on Windows.
  def outcome(files, carried, **)
    linkage = Fledge::Linkage.new(os: "windows", **)
    problems = linkage.problems(linkage.read("ext 1.0.0", files), [linkage.read("carrier 1.0.0", carried)])
    [problems.size, linkage.warnings.size]
  end

  # dyld gives the need the loaded library before it searches a run path, so
  # a copy in the gem that no run path reaches is no matter.
  def test_a_copy_that_dyld_would_not_reach_is_no_matter_when_a_dependency_carries_the_library
    files = { **raygui_macho("@rpath"), "vendor/libraylib.600.dylib" => raylib_macho("@rpath").values.first }

    assert_includes problems("darwin", files).first, "none of the run paths dyld would search"
    assert_empty beside_dependency("darwin", files, raylib_macho("@rpath"))
  end

  def test_a_dependencys_library_for_another_processor_or_system_answers_no_need
    elf = { "lib/raygui.so" => Binaries.elf(needed: %w[libraylib.so.600 libc.so.6]) }
    arm = { "lib/libraylib.so" => Binaries.elf(needed: %w[libc.so.6], soname: "libraylib.so.600", cpu: "aarch64") }

    assert_equal 1, beside_dependency("linux", elf, arm, cpu: "x86_64").size
    assert_equal 1, beside_dependency("darwin", raygui_macho("@rpath"), raylib_macho("@rpath", platform: "ios")).size
  end

  # What a dependency carries needn't come from the distribution.
  def test_a_listed_library_that_a_dependency_carries_is_refused
    linkage = Fledge::Linkage.new(os: "linux", system: %w[libraylib.so.600])
    raylib = linkage.read("raylib 1.0.0", { "lib/libraylib.so" => Binaries.elf(needed: %w[libc.so.6], soname: "libraylib.so.600") })

    assert_empty linkage.problems(linkage.read("raygui 1.0.0", { "lib/raygui.so" => Binaries.elf(needed: %w[libraylib.so.600 libc.so.6]) }), [raylib])
    assert_includes linkage.unused.join, "lists libraylib.so.600, which none of the gems' compiled files needs"
  end

  # A developer who has declared the dependency already learns why its library
  # doesn't count, and what would make it count. Declaring it again wouldn't.
  def test_a_dependencys_library_that_gives_itself_another_name_is_refused_with_what_would_make_it_count
    need = "libraylib.so.600"
    elf = { "lib/raygui.so" => Binaries.elf(needed: %w[libraylib.so.600 libc.so.6]) }
    dylib = "lib/libraylib.600.dylib"
    carried = -> (prefix) { { dylib => raylib_macho(prefix).values.first } }
    nameless = { dylib => Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib]) }
    remedy = -> (name) { "Or build raylib 1.0.0 so that the library's install name is @rpath/libraylib.600.dylib#{name}." }
    {
      ["linux", elf, { "lib/#{need}" => Binaries.elf(needed: %w[libc.so.6]) }] =>
        "its lib/#{need} without a SONAME. Or build raylib 1.0.0 so that the library's SONAME is #{need}.",
      ["linux", elf, { "lib/#{need}" => Binaries.elf(needed: %w[libc.musl-x86_64.so.1], soname: "libray.so") }] =>
        "its lib/#{need}, whose SONAME is libray.so. Or build raylib 1.0.0 so that the library's SONAME is #{need}.",
      ["darwin", raygui_macho("@rpath"), carried.call("@loader_path")] =>
        "its #{dylib}, whose install name is @loader_path/libraylib.600.dylib. #{remedy.call('')}",
      ["darwin", raygui_macho("@rpath"), nameless] => "its #{dylib} without an install name. #{remedy.call('')}",
      ["darwin", raygui_macho("@loader_path"), carried.call("@rpath")] =>
        "its #{dylib}, whose install name is @rpath/libraylib.600.dylib. Or build the gem so that the file needs @rpath/libraylib.600.dylib.",
      ["darwin", raygui_macho("@loader_path"), nameless] =>
        "its #{dylib} without an install name. #{remedy.call(', and the gem so that the file needs that name')}",
      ["darwin", raygui_macho("@loader_path"), carried.call("@loader_path")] =>
        "its #{dylib}, whose install name doesn't begin with @rpath/. #{remedy.call(', and the gem so that the file needs that name')}",
    }.each do |(os, files, dependency), reason|
      found = beside_dependency(os, files, dependency)

      assert_equal 1, found.size, reason
      assert_includes found.first, "nor the gem itself provides, so the app could not load it", reason
      assert found.first.end_with?(" The gem depends on raylib 1.0.0, but fledge doesn't accept #{reason}"), found.first
      refute_includes found.first, "add_dependency", reason
    end
  end

  # The copies for other Rubies are one sentence, whether the DLL is a gem's
  # or of Microsoft's C++ runtime or GCC's.
  def test_a_dependencys_dll_for_another_ruby_is_refused_with_what_would_make_it_count
    other = Binaries.pe(needed: %w[x64-ucrt-ruby340.dll libother.dll])
    { "libgmp-10.dll" => "LIBGMP-10.dll", "MSVCP140.dll" => "msvcp140.dll" }.each do |need, name|
      needing = { "lib/ext.so" => Binaries.pe(needed: [need, "KERNEL32.dll"]) }
      found = beside_dependency("windows", needing, { "lib/3.3/#{name}" => other, "lib/3.4/#{name}" => other })

      assert_equal 1, found.size, name
      assert found.first.end_with?(" The gem depends on raylib 1.0.0, but fledge doesn't accept its lib/3.3/#{name} and lib/3.4/#{name}, built " \
        "for another Ruby. Or use a version of raylib 1.0.0 with DLLs for the app's Ruby."), found.first
      refute_includes found.first, "add_dependency", name
    end
  end

  # Each library of a file gets the advice that would help with it.
  def test_a_library_passed_over_and_one_that_no_dependency_carries_are_two_refusals
    needing = { "lib/ext.so" => Binaries.pe(needed: %w[KERNEL32.dll libxml2-16.dll libgmp-10.dll]) }
    passed_over, borrowable = beside_dependency("windows", needing,
      { "lib/3.4/libxml2-16.dll" => Binaries.pe(needed: %w[x64-ucrt-ruby340.dll libother.dll]) })

    assert_match(/needs libxml2-16\.dll, .* built for another Ruby/, passed_over)
    assert_match(/needs libgmp-10\.dll, .*add_dependency/, borrowable)
  end

  # The gem's own copy, which no run path reaches, is what the refusal is
  # about, and the dependency's is told of beside it.
  def test_a_passed_over_library_is_told_of_beside_the_gems_own_that_dyld_would_not_reach
    files = { **raygui_macho("@rpath"), "vendor/libraylib.600.dylib" => raylib_macho("@rpath").values.first }
    found = beside_dependency("darwin", files, { "lib/libraylib.600.dylib" => raylib_macho("@loader_path").values.first })

    assert_equal 1, found.size
    assert_match(/none of the run paths dyld would search.* The gem depends on raylib 1\.0\.0, but fledge doesn't accept/, found.first)
  end

  # No name that a library gives itself makes it count for a program, and no
  # file needs a program.
  def test_a_program_is_told_of_no_library_passed_over_and_no_program_is_one
    needed = %w[libraylib.so.600 libc.so.6]
    nameless = { "lib/libraylib.so.600" => Binaries.elf(needed: %w[libc.so.6]) }
    program = Binaries.elf(needed:, program: "/lib64/ld-linux-x86-64.so.2")
    found = beside_dependency("linux", { "bin/show" => program }, nameless) +
      beside_dependency("linux", { "lib/raygui.so" => Binaries.elf(needed:) }, { "bin/libraylib.so.600" => program })

    assert_equal 2, found.size
    found.each { |refusal| refute_includes refusal, "fledge doesn't accept" }
  end

  # A program runs in a process of its own, where no gem's Ruby has loaded
  # anything, so only what its gem carries counts. The library beside it in
  # its gem, which the app's process loads, finds a dependency's as ever.
  def test_a_dependencys_library_answers_no_need_of_a_program
    raylib_elf = { "lib/libraylib.so.600" => Binaries.elf(needed: %w[libc.so.6], soname: "libraylib.so.600") }
    glibc = { needed: %w[libraylib.so.600 libc.so.6] }
    musl = { needed: %w[libraylib.so.600 libc.musl-x86_64.so.1] }
    dylib = { needed: %w[/usr/lib/libSystem.B.dylib @rpath/libraylib.600.dylib] }
    {
      "linux" => [Binaries.elf(**glibc, program: "/lib64/ld-linux-x86-64.so.2"), Binaries.elf(**glibc), raylib_elf],
      "linux-musl" => [Binaries.elf(**musl, program: "/lib/ld-musl-x86_64.so.1"), Binaries.elf(**musl), raylib_elf],
      "darwin" => [Binaries.macho(**dylib, program: true), Binaries.macho(**dylib), raylib_macho("@rpath")],
    }.each do |os, (program, library, carried)|
      found = beside_dependency(os, { "bin/show" => program, "lib/raygui.so" => library }, carried)

      assert_equal 1, found.size, "#{os}: #{found.join("\n")}"
      assert_includes found.first, "raygui 1.0.0's bin/show needs ", os
      assert_includes found.first, "nor the gem itself provides, so", os
      refute_includes found.first, "add_dependency", os
    end
  end

  def test_a_dependencys_dll_answers_no_need_of_a_program_and_the_warning_lists_none_for_one
    program = Binaries.pe(needed: %w[libgmp-10.dll KERNEL32.dll], program: "console")
    dll = Binaries.pe(needed: %w[KERNEL32.dll])
    extension = { "lib/ext.so" => Binaries.pe(needed: %w[MSVCP140.dll KERNEL32.dll]) }

    assert_equal [1, 0], outcome({ "bin/tool.exe" => program }, { "lib/libgmp-10.dll" => dll })
    assert_equal [0, 0], outcome({ "bin/tool.exe" => program, "bin/libgmp-10.dll" => dll }, {})

    # No file says whether the app or the program loads a DLL of the gem's.
    beside = Binaries.pe(needed: %w[KERNEL32.dll libxml2-16.dll libgmp-10.dll])
    assert_equal [0, 1], outcome({ "bin/tool.exe" => program, "bin/libgmp-10.dll" => beside }, { "lib/libxml2-16.dll" => dll })

    linkage = Fledge::Linkage.new(os: "windows")
    tool = linkage.read("tool 1.0.0", { **extension, "bin/tool.exe" => program, "bin/libgmp-10.dll" => dll }, name: "tool")
    assert_empty linkage.problems(tool, [linkage.read("carrier 1.0.0", { "lib/msvcp140.dll" => dll }, name: "carrier")])
    assert_equal ["msvcp140.dll of carrier"], linkage.warnings.map { |warning| warning[LISTED, 1] }
  end

  # No process loads a program, whatever its file is called.
  def test_a_program_that_a_dependency_carries_answers_no_need
    needing = { "lib/raygui.so" => Binaries.elf(needed: %w[libraylib.so.600 libc.musl-x86_64.so.1]) }
    library = Binaries.elf(needed: %w[libc.musl-x86_64.so.1], soname: "libray.so")
    program = Binaries.elf(needed: %w[libraylib.so.600 libc.musl-x86_64.so.1], program: "/lib/ld-musl-x86_64.so.1")

    assert_equal [0, 1], [library, program].map { |file| beside_dependency("linux-musl", needing, { "bin/libraylib.so.600" => file }).size }
  end

  # What is wrong with a gem of +files+ that depends on one of +carried+.
  def beside_dependency(os, files, carried, **)
    linkage = Fledge::Linkage.new(os:, **)
    linkage.problems(linkage.read("raygui 1.0.0", files), [linkage.read("raylib 1.0.0", carried)])
  end

  def raygui_macho(prefix)
    { "lib/raygui.dylib" => Binaries.macho(needed: %W[/usr/lib/libSystem.B.dylib #{prefix}/libraylib.600.dylib]) }
  end

  def raylib_macho(prefix, platform: "macos")
    { "lib/libraylib.dylib" => Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib], install_name: "#{prefix}/libraylib.600.dylib", platform:) }
  end

  def test_a_file_for_another_ruby_is_never_loaded_and_never_judged
    assert_empty problems("windows", { "lib/ext/3.4/ext.so" => Binaries.pe(needed: %w[x64-ucrt-ruby340.dll libother.dll]) },
      provided: ["x64-ucrt-ruby400.dll"])
  end

  def test_manylinux_2_39_lets_a_linux_binary_assume_what_every_distribution_has
    assert_empty problems("linux", { "lib/ext.so" => Binaries.elf(needed: %w[libz.so.1 libstdc++.so.6 ld-linux-x86-64.so.2]) })
  end

  # What a library compiled in is, or what license it is under, is not
  # a question of whether the app loads: a file with GNU libiconv's code
  # in it, as nokogiri's precompiled macOS and Windows builds have, loads
  # like any other.
  def test_code_compiled_in_is_not_judged
    iconv = "UCS-4-INTERNAL MULELAO-1 GNU MP: Cannot allocate memory yescrypt-ROMhash"

    assert_empty problems("linux", { "lib/ext.so" => Binaries.elf(needed: ["libc.so.6"], payload: iconv) })
  end

  # A process loads only code for its own processor, so a gem's library
  # for another, beside its own (raylib-bindings carries
  # lib/libraylib.x86_64.so and lib/libraylib.aarch64.so, and its Ruby
  # picks one), is never loaded and never judged: neither for what it
  # needs, nor as the gem's copy of a library another file needs. The
  # app's own processor's files are judged as ever, and a 32-bit file is
  # another processor's, since a 64-bit process loads none.
  def test_a_file_for_another_processor_is_never_loaded_and_never_judged
    files = {
      "lib/libray.x86_64.so" => Binaries.elf(needed: %w[libc.so.6]),
      "lib/libray.aarch64.so" => Binaries.elf(needed: %w[libc.so.6 libGLX.so.0], cpu: "aarch64"),
      "lib/libray.i386.so" => Binaries.elf(needed: %w[libc.so.6 libGLX.so.0], cpu: "i386"),
      "lib/libray.armhf.so" => Binaries.elf(needed: %w[libc.so.6 libGLX.so.0], cpu: "arm"),
    }
    judged = lambda do |cpu, gem|
      judge(Fledge::Linkage.new(os: "linux", cpu:), "linked 1.0.0", gem).map { |problem| problem[/\S+\.so/] }
    end

    assert_equal %w[lib/libray.aarch64.so lib/libray.armhf.so lib/libray.i386.so], judged.call(nil, files)
    assert_empty judged.call("x86_64", files)
    assert_equal %w[lib/libray.aarch64.so], judged.call("aarch64", files)

    carried = { "lib/ext.so" => Binaries.elf(needed: %w[libc.so.6 libxml2.so.2]), "lib/arm/libxml2.so.2" => files.fetch("lib/libray.aarch64.so") }
    unprovided = lambda do |cpu|
      judge(Fledge::Linkage.new(os: "linux", cpu:), "linked 1.0.0", carried).grep(/needs libxml2/).size
    end
    assert_equal [0, 1], [unprovided.call(nil), unprovided.call("x86_64")]
  end

  # The same holds of Mach-O and PE: an Intel bundle on an arm64 Mac,
  # whose Ruby Rosetta does not translate, and an ARM64 DLL in an x64
  # app, or an x64 one in an ARM64 app.
  def test_a_mach_o_or_pe_file_for_another_processor_is_never_judged
    intel = Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib /usr/local/opt/libxml2/lib/libxml2.2.dylib], cpu: "x86_64")
    arm = Binaries.pe(needed: %w[KERNEL32.dll libxml2-16.dll], cpu: "aarch64")
    x64 = Binaries.pe(needed: %w[libgmp-10.dll KERNEL32.dll])
    judged = -> (os, cpu, file) { judge(Fledge::Linkage.new(os:, cpu:), "linked 1.0.0", { "lib/ext" => file }).size }

    assert_equal [1, 0, 1], [judged.call("darwin", nil, intel), judged.call("darwin", "aarch64", intel), judged.call("darwin", "x86_64", intel)]
    assert_equal [0, 1], [judged.call("windows", "x86_64", arm), judged.call("windows-arm64", "aarch64", arm)]
    assert_equal [1, 0], [judged.call("windows", "x86_64", x64), judged.call("windows-arm64", "aarch64", x64)]
  end

  # On Windows a DLL of the runtime's counts only where the app's Ruby
  # searches for one an extension imports by name (RuntimeContents#libraries):
  # a gem's DLL that needs libgmp-10.dll loads with the runtime's copy in
  # its bin folder, and is refused when the runtime holds it only
  # beside another gem's extension, where Windows would not look.
  def test_on_windows_a_runtime_dll_counts_only_where_the_apps_ruby_searches
    windows = Fledge::Platform.find("x64-mingw-ucrt")
    dll = Binaries.pe(needed: %w[libgmp-10.dll KERNEL32.dll])
    Dir.mktmpdir do |dir|
      judged = lambda do |place|
        runtime = Fledge::RuntimeContents.read(FakeRuntime.write(dir, windows, extra: [Fledge::Entry.file(place, "MZ")]))
        judge(Fledge::Linkage.new(os: "windows", cpu: "x86_64", provided: runtime.libraries), "linked 1.0.0", { "lib/linked.so" => dll })
      end

      assert_empty judged.call("ruby/bin/libgmp-10.dll")
      refusal = "linked 1.0.0's lib/linked.so needs libgmp-10.dll, which neither windows, nor Fledge's runtime, nor the gem " \
        "itself, nor a gem it depends on provides, so the app could not load it on another computer. Build the gem so that it carries " \
        "the library, depends (add_dependency in its gemspec) on a gem that carries it, or links it statically."
      assert_equal [refusal], judged.call("ruby/lib/ruby/gems/4.1.0+5/extensions/x64-mingw-ucrt/4.1.0+5/fiddle-1.1.8/libgmp-10.dll")
    end
  end

  # A loader loads only its own system's format, so a Linux gem's copy of
  # a Windows DLL, say, is never loaded and never judged.
  def test_a_file_for_another_systems_loader_is_never_judged
    assert_empty problems("linux", { "vendor/win/ext.dll" => Binaries.pe(needed: %w[libgmp-10.dll KERNEL32.dll]) })
  end

  # dyld loads a file only into a process for the platform it was built
  # for, so an iOS library that a gem carries provides nothing to its macOS files.
  def test_a_mach_o_file_for_ios_provides_nothing_on_macos
    needs = { "lib/raygui.dylib" => Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib @rpath/libraylib.600.dylib]) }
    library = -> (platform) { Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib], install_name: "@rpath/libraylib.600.dylib", platform:) }

    assert_empty problems("darwin", needs.merge("macos/libraylib.dylib" => library.call("macos")))
    assert_equal 1, problems("darwin", needs.merge("ios/libraylib.dylib" => library.call("ios"))).size
  end

  # fledge android project lists the gems whose files it refuses, and no
  # others.
  def test_only_a_gem_whose_file_would_not_load_on_a_phone_is_refused
    Dir.mktmpdir do |root|
      { "fine" => %w[libc.so], "broken" => %w[libc.so libSDL3.so] }.each do |gem, needed|
        FileUtils.mkdir_p(File.join(root, "gems", gem))
        File.binwrite(File.join(root, "gems", gem, "#{gem}.so"), Binaries.elf(needed:))
      end
      linkage = Fledge::MobileProject::AndroidLinkage.new

      problems = linkage.zipped(File.join(root, "project"), root, { "gems/fine" => "fine 1.0.0", "gems/broken" => "broken 1.0.0" })

      assert_equal 1, problems.size, problems.join("\n")
      assert_equal ["broken 1.0.0"], linkage.refused
    end
  end

  # What a gem needs once it's put right isn't known, nor what a file needs
  # that a host replaced, so a check that refuses either calls no host library
  # unused.
  def test_a_host_library_isnt_called_unused_while_android_refuses_a_file
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, "gems", "broken"))
      File.binwrite(File.join(root, "gems", "broken", "broken.so"), Binaries.elf(needed: %w[libc.so.6]))
      refused, replaced = 2.times.map { Fledge::MobileProject::AndroidLinkage.new(host: ["libSDL3.so"]) }
      project = File.join(root, "project")

      assert_equal 1, refused.zipped(project, root, { "gems/broken" => "broken 1.0.0" }).size
      assert_equal 1, replaced.problems(project, [["x86_64", "libheld.so", "held 1.0.0", "lib/held.so"]]).size
      assert_equal [[], []], [refused.unused, replaced.unused]
    end
  end

  # A file built for glibc is refused on musl. What its build for musl needs of
  # the distribution isn't known, so a listed library that it needs isn't one to
  # remove.
  def test_a_library_that_a_refused_file_needs_is_not_called_unused
    linkage = Fledge::Linkage.new(os: "linux-musl", system: ["libxml2.so.2"])
    built_for_glibc = Binaries.elf(needed: %w[libc.so.6 libxml2.so.2])

    assert_equal 1, judge(linkage, "markup 1.0.0", { "lib/markup.so" => built_for_glibc }).size
    assert_empty linkage.unused
  end
end
