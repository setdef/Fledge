# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"

# What Fledge::NativeBuild says about a compiled file that needs a newer
# system than the oldest its platform's apps run on: a compiler targets
# the computer it runs on unless told otherwise.
class NativeBuildFloorsTest < Minitest::Test
  def problems(platform, files)
    entries = files.map { |path, content| Fledge::Entry.file(path, content) }
    Fledge::NativeBuild::Floors.problems("redcarpet 3.6.1", entries, Fledge::Platform.find(platform))
  end

  def warnings(name, files, opt_in: false, **)
    entries = files.map { |path, content| Fledge::Entry.file(path, content) }
    platform = Fledge::Platform.find(name)
    Fledge::NativeBuild::Floors.warnings("redcarpet 3.6.1", entries, platform, floor: platform.linux_floor(opt_in:), **)
  end

  def test_a_mach_o_file_for_a_newer_macos_than_the_platforms_oldest_is_a_problem
    found = problems("arm64-darwin", {
      "lib/redcarpet.bundle" => Binaries.macho(minos: "27.0"),
      "lib/old.bundle" => Binaries.macho(minos: "15.0"),
      "lib/redcarpet.rb" => "require 'redcarpet.bundle'\n",
    })

    assert_equal [
      "redcarpet 3.6.1's lib/redcarpet.bundle needs macOS 27.0, and the app for arm64-darwin runs on macOS 26.0 and later. " \
        "To have the app need macOS 27.0, write macos { minimum-version \"27.0\" } in fledge.kdl. " \
        "Otherwise compile the gem with MACOSX_DEPLOYMENT_TARGET=26.0, which Fledge sets, so check its extconf.rb does not override it.",
    ], found
  end

  # A person who builds with the Fledge in an app didn't compile what the app
  # has, and no gem brought it.
  def test_a_warning_of_a_file_that_an_app_has_says_who_can_lower_what_it_needs
    files = { "lib/redcarpet.so" => Binaries.elf(needed: %w[libstdc++.so.6 libc.so.6], versions: %w[GLIBCXX_3.4.30 GLIBC_2.41]) }

    assert_equal [
      "Engine has the file so. Whoever builds Engine can lower that, on a Linux with an older glibc, such as AlmaLinux 8.",
      "Engine has the file so. Whoever builds Engine can lower that, on AlmaLinux 8 with its gcc-toolset compiler, such as gcc-toolset-14-gcc-c++.",
    ], warnings("x86_64-linux", files, holder: "Engine").map { |warning| warning[/Engine has.*/] }
  end

  # A project that says its app needs a newer macOS takes files that need
  # up to that one.
  def test_a_file_may_need_as_new_a_macos_as_the_app_does
    entries = { "lib/exact.bundle" => "27.0", "lib/older.bundle" => "15.0", "lib/newer.bundle" => "27.1" }
      .map { |path, minos| Fledge::Entry.file(path, Binaries.macho(minos:)) }
    platform = Fledge::Platform.find("arm64-darwin").needing_macos("27.0")

    found = Fledge::NativeBuild::Floors.problems("redcarpet 3.6.1", entries, platform)

    assert_equal [
      "redcarpet 3.6.1's lib/newer.bundle needs macOS 27.1, and the app for arm64-darwin runs on macOS 27.0 and later. " \
        "To have the app need macOS 27.1, write macos { minimum-version \"27.1\" } in fledge.kdl. " \
        "Otherwise compile the gem with MACOSX_DEPLOYMENT_TARGET=27.0, which Fledge sets, so check its extconf.rb does not override it.",
    ], found
  end

  # A compiled file needs the glibc it was compiled with or a newer one,
  # and the developer's computer may have a newer glibc than the
  # runtime's floor. The app runs wherever that glibc is, so the file is
  # no problem, but the build says what the app now needs, and why, so
  # that the developer can build on an older system.
  def test_an_elf_file_that_needs_a_newer_glibc_than_the_platforms_oldest_is_a_warning_not_a_problem
    files = {
      "lib/redcarpet.so" => Binaries.elf(needed: ["libc.so.6"], versions: %w[GLIBC_2.2.5 GLIBC_2.41]),
      "lib/old.so" => Binaries.elf(needed: ["libc.so.6"], versions: %w[GLIBC_2.34]),
      "lib/plain.so" => Binaries.elf(needed: ["libc.so.6"]),
    }

    assert_empty problems("x86_64-linux", files)
    assert_equal %w[2.41 2.34].map { |version|
      "redcarpet 3.6.1's lib/#{(version == '2.41') ? 'redcarpet' : 'old'}.so needs glibc #{version}, so the app for x86_64-linux " \
        "runs only on Linux with glibc #{version} or newer, where Fledge's runtime runs on glibc 2.28 and later. Fledge compiled " \
        "it on this computer, and a compiled file needs the glibc it was compiled with or a newer one: build the app on a Linux " \
        "with an older glibc, such as AlmaLinux 8, to lower that."
    }, warnings("x86_64-linux", files)
  end

  # A compiler targets the libstdc++ of the computer it runs on as it
  # does the glibc, and a newer GCC's std::to_chars needs
  # GLIBCXX_3.4.29 though it needs nothing newer of glibc, so no glibc
  # warning comes with it. The Linux of the platform's oldest glibc may
  # have an older libstdc++, so the warning says which version the file
  # needs, and that the app may not load there.
  def test_an_elf_file_that_needs_a_newer_libstdcxx_than_the_platforms_oldest_is_a_warning
    files = {
      "lib/redcarpet.so" => Binaries.elf(needed: %w[libstdc++.so.6 libc.so.6], versions: %w[GLIBCXX_3.4.21 GLIBCXX_3.4.29 CXXABI_1.3.9 GLIBC_2.2.5]),
      "lib/at_the_floor.so" => Binaries.elf(needed: %w[libstdc++.so.6 libc.so.6], versions: %w[GLIBCXX_3.4.24 CXXABI_1.3.11 GLIBC_2.2.5]),
      "lib/plain.so" => Binaries.elf(needed: ["libc.so.6"]),
    }

    assert_equal [
      "redcarpet 3.6.1's lib/redcarpet.so needs GLIBCXX_3.4.29 of libstdc++, so the app for x86_64-linux may not start on a Linux " \
        "with glibc 2.28, the oldest Fledge's runtime runs on, where libstdc++ may have no newer than GLIBCXX_3.4.24 and CXXABI_1.3.11. Fledge compiled it on this " \
        "computer: build the app on AlmaLinux 8 with its gcc-toolset compiler, such as gcc-toolset-14-gcc-c++, to lower that.",
    ], warnings("x86_64-linux", files)
  end

  def test_a_file_newer_in_both_libstdcxx_families_names_both_and_a_precompiled_one_says_what_lowers_them
    files = { "lib/redcarpet.so" => Binaries.elf(needed: %w[libstdc++.so.6 libc.so.6], versions: %w[GLIBCXX_3.4.9 CXXABI_1.3.13 GLIBC_2.2.5]) }
    found = warnings("x86_64-linux", files, precompiled: true)

    assert_equal 1, found.size
    assert_includes found.first, "needs CXXABI_1.3.13 of libstdc++"
    assert_includes found.first, "The gem arrived compiled: have Bundler compile it from its source, with force_ruby_platform: true"
    assert_includes found.first, "AlmaLinux 8 with its gcc-toolset compiler"
  end

  def test_a_file_that_needs_newer_libstdcxx_and_glibc_warns_of_each
    files = { "lib/redcarpet.so" => Binaries.elf(needed: %w[libstdc++.so.6 libc.so.6], versions: %w[GLIBCXX_3.4.30 GLIBC_2.41]) }

    assert_equal ["needs glibc 2.41", "needs GLIBCXX_3.4.30 of libstdc++"], warnings("x86_64-linux", files).map { |warning| warning[/needs [^,]+/] }
  end

  def test_a_file_for_another_processor_is_not_judged_by_the_platforms_libstdcxx
    arm = Binaries.elf(cpu: "aarch64", needed: %w[libstdc++.so.6 libc.so.6], versions: %w[GLIBCXX_3.4.29 GLIBC_2.17])

    assert_empty warnings("x86_64-linux", { "lib/libfoo.aarch64.so" => arm })
    assert_equal 1, warnings("aarch64-linux", { "lib/libfoo.aarch64.so" => arm }, opt_in: true).size
  end

  # ARM64's default runtime runs on no Linux older than glibc 2.39's, which
  # has GLIBCXX_3.4.29, so a file that needs it is a warning only on the
  # opt-in runtime, and one that needs more is told of a Linux of 2.39.
  def test_arm64s_files_are_judged_by_the_floor_of_the_runtime_the_app_is_built_on
    libstdcxx = { "lib/libfoo.so" => Binaries.elf(cpu: "aarch64", needed: %w[libstdc++.so.6 libc.so.6], versions: %w[GLIBCXX_3.4.29 GLIBC_2.17]) }
    glibc = { "lib/libfoo.so" => Binaries.elf(cpu: "aarch64", needed: ["libc.so.6"], versions: %w[GLIBC_2.17 GLIBC_2.41]) }

    assert_empty warnings("aarch64-linux", libstdcxx)
    assert_includes warnings("aarch64-linux", libstdcxx, opt_in: true).join, "on a Linux with glibc 2.28, "
    default = warnings("aarch64-linux", glibc).join
    assert_includes default, "where Fledge's runtime runs on glibc 2.39 and later."
    assert_includes default, "with an older glibc, such as AlmaLinux 10, to lower that."
    assert_includes warnings("aarch64-linux", glibc, opt_in: true).join, "runs on glibc 2.28 and later."
  end

  # An extconf.rb's Makefile installs the extension into the gem's require
  # path, and RubyGems keeps a copy in the extensions folder: the same
  # bytes at two paths, one file to the app (Fledge::CompiledGem), so one
  # warning, not one for each path.
  def test_the_same_file_at_two_paths_is_one_warning
    elf = Binaries.elf(needed: ["libc.so.6"], versions: %w[GLIBC_2.2.5 GLIBC_2.41])
    files = { "lib/redcarpet.so" => elf, "redcarpet.so" => elf.dup, "lib/other.so" => Binaries.elf(needed: ["libc.so.6"], versions: %w[GLIBC_2.34]) }

    assert_equal ["lib/redcarpet.so", "lib/other.so"], warnings("x86_64-linux", files).map { |warning| warning[/'s (\S+) needs/, 1] }
  end

  # A build that leaves a library for each processor, as a gem for every
  # platform carries one, loads only its own: a file for another
  # processor never loads in the app, so its floor raises nothing.
  def test_an_elf_file_for_another_processor_is_not_judged_by_the_platforms_glibc
    arm = Binaries.elf(cpu: "aarch64", needed: ["libc.so.6"], versions: %w[GLIBC_2.17 GLIBC_2.41])
    x86 = Binaries.elf(needed: ["libc.so.6"], versions: %w[GLIBC_2.2.5 GLIBC_2.41])
    files = { "lib/libfoo.aarch64.so" => arm, "lib/libfoo.x86_64.so" => x86 }

    assert_equal ["lib/libfoo.x86_64.so"], warnings("x86_64-linux", files).map { |warning| warning[%r{lib/\S+}] }
    assert_equal ["lib/libfoo.aarch64.so"], warnings("aarch64-linux", files).map { |warning| warning[%r{lib/\S+}] }
  end

  def test_a_mach_o_file_for_another_processor_is_not_judged_by_the_platforms_macos
    assert_empty problems("arm64-darwin", { "lib/libfoo.x86_64.bundle" => Binaries.macho(cpu: "x86_64", minos: "15.0") })
  end

  # The glibc the app needs is the newest any of its files for its
  # processor needs, and never less than the runtime's floor: a file for
  # another processor never loads in the app, so its glibc is not the
  # app's. A platform without glibc needs none, and an app with no ELF
  # file is read by no tool.
  def test_the_apps_glibc_is_the_newest_its_files_for_its_processor_need
    files = {
      "lib/newer.so" => Binaries.elf(needed: %w[libc.so.6], versions: %w[GLIBC_2.34]),
      "lib/newest.so" => Binaries.elf(needed: %w[libc.so.6], versions: %w[GLIBC_2.2.5 GLIBC_2.41]),
      "lib/other.so" => Binaries.elf(cpu: "aarch64", needed: %w[libc.so.6], versions: %w[GLIBC_2.17 GLIBC_2.41]),
      "lib/plain.so" => Binaries.elf(needed: %w[libc.so.6]),
      "main.rb" => "puts 1\n",
    }
    glibc = lambda do |chosen, platform = "x86_64-linux", **options|
      entries = files.slice(*chosen).map { |path, content| Fledge::Entry.file(path, content) }
      Fledge::NativeBuild::Floors.glibc(entries, Fledge::Platform.find(platform), floor: "2.28", **options)
    end

    assert_equal "2.41", glibc.call(files.keys)
    assert_equal "2.34", glibc.call(files.keys - ["lib/newest.so"])
    assert_equal "2.28", glibc.call(%w[lib/plain.so lib/other.so])
    assert_equal "2.41", glibc.call(%w[lib/other.so], "aarch64-linux")
    assert_equal "2.39", glibc.call(%w[lib/newer.so], floor: "2.39")
    assert_equal "2.28", Fledge::NativeBuild::Floors.glibc([Fledge::Entry.file("main.rb", "puts 1\n")], Fledge::Platform.find("x86_64-linux"), floor: "2.28")
    assert_nil Fledge::NativeBuild::Floors.glibc([], Fledge::Platform.find("arm64-darwin"), floor: nil)
  end

  def test_a_platform_without_that_floor_judges_no_file_by_it
    assert_empty problems("x86_64-linux", { "lib/redcarpet.bundle" => Binaries.macho(cpu: "x86_64", minos: "15.0") })
    assert_empty warnings("x64-mingw-ucrt", { "lib/redcarpet.so" => Binaries.elf(needed: ["libc.so.6"], versions: %w[GLIBC_2.99]) })
    assert_empty problems("arm64-darwin", {
      "lib/redcarpet.so" => Binaries.elf(needed: ["libc.so.6"], versions: %w[GLIBC_2.99]),
      "lib/redcarpet.dll" => Binaries.pe(needed: %w[KERNEL32.dll]),
    })
  end
end
