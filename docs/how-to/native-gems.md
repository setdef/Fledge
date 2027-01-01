# Ship gems with C extensions

A gem with a C extension, such as `sqlite3` or `nokogiri`, arrives in one of two forms: precompiled, as a build for one platform, or as source that compiles when it installs. `fledge build` handles both, and checks that every compiled file can load on a computer other than yours. This guide covers what each platform needs from you.

## Compile from source

When `Gemfile.lock` locks a gem as source (its platform is `ruby`), fledge compiles it with the runtime's Ruby and RubyGems, as `gem install` would, with any build options you gave Bundler (`fledge bundle config set build.GEM ...`). So the build computer needs what compiling needs, as for any `bundle install`:

| Platform | The computer that builds needs |
| - | - |
| macOS | Xcode's command line tools (`xcode-select --install`) |
| Linux | a C compiler and `make`, such as Debian's and Ubuntu's `build-essential`, and the development package of each library the gem compiles against |
| Windows | MSYS2's toolchain, as RubyInstaller's installer with the devkit or its `ridk install` sets it up; fledge puts it on the build's `PATH`, as `gem install` does |

On Windows, fledge uses the MSYS2 that `bundle install` uses with your Ruby: the folder in the environment variable `MSYS2_PATH`, or else the MSYS2 in or beside your Ruby's folder, where RubyInstaller puts it, or else another on the computer, such as `C:\msys64`.

fledge installs for the build only the gems the app gets ([Which gems ship](gem-sources.md#which-gems-ship)). An extension whose `extconf.rb` needs a gem of another group, such as a build tool in `development`, fails to compile, as that gem isn't there. List the group in Bundler's `with` setting (`fledge bundle config set --local with development`), or move the gem out of the group. Either way the gem ships in the app too.

Ruby carries some gems with extensions, such as `fiddle`. An app gets the version your `Gemfile.lock` locks, so when that isn't the carried one, the build compiles it, and a new release of Fledge can carry another version. When such a gem doesn't compile, or fledge refuses its compiled file, the message starts with the version that Fledge's Ruby carries and the command that locks it, such as `fledge bundle update fiddle`.

When a gem's extension fails to compile, fledge prints the compiler's output and one line naming the gem, and stops. When your computer's C compiler or `make` doesn't run, fledge says so after that line, with what to install.

On Windows, fledge also says which packages of MSYS2 the gem's gemspec asks for and your MSYS2 lacks, with the command that installs them. A gemspec lists them in its metadata, as `msys2_mingw_dependencies` and `msys2_dependencies`. RubyInstaller installs those packages when it installs the gem, and fledge doesn't. A gem can need a package that its gemspec doesn't list, so read the compiler's output too.

> [!WARNING]
> Some gems' `extconf.rb` skips the build and exits successfully when a library it needs is missing. The app would then carry the gem without its extension, and fail when the program requires it. fledge warns when a gem that lists an extension leaves no shared library: read the build's output above the warning, and install what it names.

Only a Mac compiles gems for a Mac app or an iOS app. To build either on Linux or Windows, [compile its gems once on a Mac](compile-once-on-a-mac.md). For a Windows app and a Linux app, `fledge build` also [compiles them on another computer](#compile-for-another-platform).

### Windows without MSYS2

On a Windows computer without MSYS2, fledge builds an app when none of its gems has to be compiled there: each is Ruby alone, or `Gemfile.lock` locks [its precompiled build](#use-a-precompiled-build) for the app's platform. That goes for [an app for another platform](#compile-for-another-platform) too. For an Android project, a gem that has to be compiled for the phone [needs MSYS2 or Git for Windows](phones.md#gems-with-extensions) only when its build runs a shell. A gem that a Rakefile builds needs MSYS2 when a gem it depends on has an extension, since fledge compiles that one for your computer too.

fledge can't compile a gem there for a Windows or a Linux app, even when a C compiler and `make` are on `PATH`. It stops before it compiles anything, and lists every gem of the app that has to be compiled:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge build
fledge build: This computer has no MSYS2, which Fledge compiles gems with on Windows. These gems of the app have to be compiled:
fledge build:   fast_blank 1.0.1
fledge build:   pg 1.7.1 (its gemspec asks for MSYS2's mingw-w64-ucrt-x86_64-postgresql)
fledge build: Install MSYS2 from https://msys2.org/, or with ridk install if your Ruby is RubyInstaller's. Then run this in MSYS2's shell, and build again:
fledge build:   pacman -S --needed make mingw-w64-ucrt-x86_64-toolchain mingw-w64-ucrt-x86_64-postgresql
```
<!-- SPDX-SnippetEnd -->

To build the app without MSYS2, lock a precompiled build of each gem in the list, or build it on a Mac or Linux with [`--target`](#compile-for-another-platform).

<a id="compile-for-windows-on-another-computer"></a>

## Compile for another platform

`fledge build --target` compiles each gem that has a C or C++ extension and no build locked for the platform, on these computers:

| Platform | Computers that compile its gems |
| - | - |
| `x64-mingw-ucrt`, `aarch64-mingw-ucrt` | a Mac, Linux with glibc, and Windows with the other processor |
| `x86_64-linux`, `aarch64-linux` | a Mac, Windows, and Linux with glibc on the other processor |
| `x86_64-linux-musl`, `aarch64-linux-musl` | a Mac, Windows, and Linux with glibc |

For Windows on x64:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge build --target x64-mingw-ucrt
/Users/you/greet/dist/Greet-x64-mingw-ucrt.zip
```
<!-- SPDX-SnippetEnd -->

The build writes the app's archive, and the [installers](../reference/platforms.md#installers-for-another-platform) and [packages](packages.md) that `fledge.kdl` asks for. [Build your app for every platform](every-platform.md) covers the rest of building on another computer.

You need `make`, which a Mac has with Xcode's command line tools and Linux has in `build-essential` or `make`. A Windows computer needs the MSYS2 that it [compiles its own gems with](#compile-from-source). Some gems' builds need another tool: `sqlite3`'s stops without `pkg-config` ([A gem that builds a C library](phones.md#a-gem-that-builds-a-c-library) says how to install it). The first such build downloads the compiler, [llvm-mingw](https://github.com/mstorsjo/llvm-mingw), from its project's release, and checks its SHA-256. fledge says what it downloads, how large it is, and which gems it compiles. One download serves every platform:

| Computer | Download | Once unpacked |
| - | - | - |
| Mac | 125 MB | 580 MB |
| Linux on x86-64 | 84 MB | 460 MB |
| Linux on ARM64 | 78 MB | 460 MB |
| Windows on x64 | 191 MB | 590 MB |
| Windows on ARM64 | 186 MB | 570 MB |

A Linux computer needs glibc 2.34 or later. llvm-mingw has no build that runs on Linux with musl.

For a Linux app, the first build also downloads the system's files that a gem compiles against: the C library's headers and link files, and GCC's C++ library. fledge takes them from who publishes them, and checks each by SHA-256:

| Platform | Files | Download | Once unpacked |
| - | - | - | - |
| `x86_64-linux` | seven packages of Debian 10, from `archive.debian.org` | 11 MB | 50 MB |
| `aarch64-linux` | six of the same for ARM64, and one of Debian 11 | 9 MB | 41 MB |
| `x86_64-linux-musl` | musl 1.2.3 and GCC's libraries, from the release of [musl-toolchain](https://github.com/bazel-contrib/musl-toolchain) | 86 MB | 34 MB |
| `aarch64-linux-musl` | the same for ARM64 | 79 MB | 29 MB |

A gem compiled with them for Linux with glibc needs glibc 2.28 at most, so it runs wherever the app's runtime does. One for Linux with musl needs neither `libstdc++` nor `libgcc_s` on the computer that runs the app, unless the gem carries the shared standard library of Rust, as `ferro-std` does ([Linux with musl](#linux-with-musl)).

fledge keeps the downloads and what it unpacks in its cache, in `~/.cache/fledge/runtimes/tools`, or below `XDG_CACHE_HOME` when that is set. You can delete the folder: the next build that needs one downloads it again. A computer that can't reach the internet takes them [from a folder, a mirror, or a copied cache](runtimes.md#llvm-mingw-for-gems-compiled-for-another-platform).

### What compiles

A gem compiles whether an `extconf.rb`, a Rakefile, CMake, or a `configure` script builds it, and so does a C library that the gem builds with `mini_portile2`, as `nokogiri` and `sqlite3` do. The build stops before it compiles anything, naming each such gem, when a gem:

- is written in Rust, and your Rust lacks the platform's standard library ([Gems written in Rust](#gems-written-in-rust));
- has a library that the `ffi-compiler` gem builds;
- has a build option in Bundler's settings that leads to a folder or a program of your computer, such as `--with-xml2-dir=/opt/homebrew/opt/libxml2` or `--with-xml2-config=/usr/bin/xml2-config`. The libraries there are for your computer. Other build options hold as they do on the platform.

For such a gem, lock a build for the platform when the gem publishes one, or build the app on that platform.

### What a gem's build reads of the platform

A gem's `extconf.rb`, its Rakefile, and what they load choose sources and flags for the platform as they do when the gem compiles there. These are true too while a gem [compiles for a phone](phones.md#gems-with-extensions):

| In the gem's build | What it is |
| - | - |
| `RUBY_PLATFORM`, `Ruby::PLATFORM`, `RbConfig::CONFIG["arch"]` | the platform that the gem compiles for |
| `CROSS_COMPILING` | your computer's platform. It is `nil` when a gem compiles for your computer's platform. |
| `RUBY_DESCRIPTION`, `File::ALT_SEPARATOR` | your computer's |

The programs that the build starts run on your computer. If you write such a gem, choose how to start one by your computer's platform, which `CROSS_COMPILING || RUBY_PLATFORM` is in every build:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
computer = CROSS_COMPILING || RUBY_PLATFORM
script = computer.match?(/mingw|mswin/) ? ["cmd", "/c", "generate.bat"] : ["sh", "generate.sh"]
system(*script, exception: true)
```
<!-- SPDX-SnippetEnd -->

Windows can't start a script such as a library's `configure` by its path. When Ruby in a build on Windows starts a file that way, and its first line has `sh`, `bash`, or `dash` as its interpreter, fledge starts it with `sh`.

### Gems written in Rust

A gem written in Rust compiles with your Rust, given Rust's standard library for the platform. For Windows on x64:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ rustup target add x86_64-pc-windows-gnullvm
```
<!-- SPDX-SnippetEnd -->

For Windows on ARM64, add `aarch64-pc-windows-gnullvm`, and for Linux on x86-64 `x86_64-unknown-linux-gnu` or, with musl, `x86_64-unknown-linux-musl`. For Linux on ARM64, the names start with `aarch64`. A gem that uses `rb_sys` also needs `libclang`, as it does when it compiles for your computer.

### Libraries

A gem compiled this way never links a library of your computer's. It finds the ones that the app's Ruby is built with (OpenSSL and libyaml), the system's own, and whatever the gem builds. When its `extconf.rb` looks for another, one of two things happens:

- The gem doesn't compile. fledge says which library it looked for.
- The gem compiles without it. fledge prints a warning that names the gem and the library, or the header or pkg-config package that its `extconf.rb` looked for, since the gem may lack a feature that it has when it is compiled on a computer of the platform where that library is installed.

### When a gem doesn't compile

The message has the last lines of the build's output, and the path of a file in `~/.cache/fledge/logs` that has all of it, with the log of mkmf's checks. You can delete that folder too.

### How such a gem differs

- On x64 Windows, a C++ exception that one gem's extension throws and another's catches is caught by its type when both were compiled this way, or both on Windows. Between a gem compiled this way and one that arrived compiled with GCC, only `catch (...)` catches the other's exception.
- An `extconf.rb` that asks what the compiler can do can get another answer from llvm-mingw's Clang than from the platform's GCC, and compile another version of a function.
- For Linux with glibc, a C++ extension is compiled with the C++ library of GCC 8, and with musl, of GCC 11. A gem that needs a newer one, as `<span>` of C++20 does with GCC 8's, doesn't compile.

## Use a precompiled build

A gem's precompiled builds are locked only for the platforms in `Gemfile.lock`'s `PLATFORMS`. When the lockfile has no build for the platform you're building on, fledge says so and names the command to add it:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge bundle lock --add-platform x86_64-linux
```
<!-- SPDX-SnippetEnd -->

Run it on any computer, commit the lockfile, and build again. fledge picks the build Bundler would pick on each platform, and falls back to the source build when a precompiled one requires a Ruby other than the runtime's.

## Libraries from another gem

A gem's compiled file can need a shared library that another gem carries, as `ferro-kdl`'s extension needs the libraries of `ferro-std` and `ferro-rb_sys`. Whether fledge accepts the gem depends on the platform:

| Platform | fledge accepts a library that |
| - | - |
| Linux with glibc | a gem it depends on carries, when the library's SONAME is the name that the file needs |
| macOS | a gem it depends on carries, when the library's install name is the name that the file needs, and that name begins with `@rpath/` |
| Windows | a gem it depends on carries, when the DLL's file name is the name that the file needs, in any case, and the DLL isn't for another Ruby. A DLL that needs another Ruby's DLL, such as `x64-ucrt-ruby340.dll`, can't load in the app. Unless the DLL is the extension of the gem that carries it, fledge also [warns](#windows-the-dlls-that-a-gems-extension-needs), since the app runs only when Ruby code loads the DLL first. |
| Linux with musl | a gem it depends on carries, when the library's file name is the name that the file needs, in the same case |

A gem depends on those its gemspec lists with `add_dependency`, and on those they depend on in turn. A library that only some other gem of your app carries doesn't count, and neither does one for another processor or system. For a program that a gem carries, such as an `.exe`, no other gem's library counts, a dependency's included.

The program runs in a process of its own, which doesn't have the libraries that Ruby loaded in the app's. It may find a dependency's library another way: Windows searches `PATH` for the DLLs that a program needs, and a gem's Ruby can add a folder there before it starts the program. fledge can't tell whether that happens, so it refuses the gem. Build the gem so that it carries the library where the program finds it, or links it statically.

When fledge refuses a gem for a library that another gem carries, list that gem in the refused gem's gemspec with `add_dependency`. The message says so for each library that fledge would accept from a dependency. On macOS, those are the ones that the file needs by a name that begins with `@rpath/`.

A gem that the refused one depends on can have a library with that file name that fledge doesn't accept for a reason in this table. The message then says which gem and which file, what is wrong, and what to change, unless it's a program that needs the library:

| Platform | The library |
| - | - |
| Linux with glibc | has no SONAME, or another one than the name that the file needs |
| macOS | has no install name, or another one than the name that the file needs, or neither name begins with `@rpath/` |
| Windows | is for another Ruby |

If you write such a gem for macOS or Linux, require the gem that carries the library before your extension. Once Ruby has loaded the library, the system's loader gives it to each file that needs that name, whichever folder it is in.

Give the library the kind of name that fledge looks for: a SONAME on Linux with glibc, and an install name that begins with `@rpath/` on macOS. The loaders also find a loaded library by other names, which fledge doesn't accept: glibc's by the file name that it searched for, and macOS's by an install name that is an absolute path.

On Linux with musl, have an extension of the gem that carries the library need it too, and give that extension a run path to the library's folder, such as `$ORIGIN`. musl's loader knows a library by its file name only when the loader itself found the file, so it doesn't give other files a library that Ruby code opened by its path.

> [!WARNING]
> fledge doesn't check how a gem's Ruby loads its files, or in which order. When your gem requires its extension first, `fledge build` succeeds, and the app stops with a `LoadError`.

On Windows that is enough only when the DLL is the extension of the gem that you require, which Ruby loads by its path. The gem that carries any other DLL also has to [load it by its path](#windows-the-dlls-that-a-gems-extension-needs).

## Run paths

A compiled file's run paths (RUNPATH or RPATH in a Linux file, `LC_RPATH` in a macOS file) list the folders where the loader looks first for the libraries the file needs. A build puts folders of the computer that builds there: Ruby's build tools list the runtime's library folder, and a precompiled gem can list its author's Ruby. Those folders differ on every computer the app goes to.

In a desktop app, for every compiled file of every gem that is in the format its system loads (ELF on Linux, Mach-O on macOS), whoever compiled it and wherever the gem is (a gem server, git, or a folder inside or outside your project, with or without an extension), and for every library the app carries, fledge keeps each run path that is relative to the file, in order, and takes out every other:

| Platform | Run paths that stay | Run paths that go |
| - | - | - |
| Linux | `$ORIGIN` and `${ORIGIN}`, alone or followed by a path | absolute paths, and paths relative to the working directory |
| macOS | `@loader_path`, alone or followed by a path | absolute paths, paths relative to the working directory, and `@executable_path`, which leads from whichever program loads the file |

On Linux, a file left with none lists `$ORIGIN`, its own folder. On macOS, fledge deletes the entries and signs the file ad hoc again, as Apple Silicon runs only signed code. Each part of a universal file keeps only its own run paths that are relative to the file, whichever run paths the other parts list. fledge tells a file's format by its first bytes, so a file that only begins like a Mach-O file, such as a Java class file, ships as it is. A file with nothing to take out ships byte for byte as its gem has it, and so does a file for another system, such as a macOS file in a gem that a Linux app carries. A Windows app's files have no run paths to take out. The compiled files of your project that no gem's folder holds ship as you have them, and so does the `.gem` file in the app's `cache` folder, but for [the signatures in a signed Mac app](signing.md#the-gem-files-in-a-signed-mac-app).

On macOS, fledge looks for the libraries you list in `libraries` of `accept-additional-license-obligations` on your computer with the run paths the gems' files came with, so a library in a folder that only an absolute run path leads to is found. Every step after that search uses the files as they ship: the check that each library a file needs is where the app loads it, and the files written into the app. A gem whose library only a run path that goes could reach is refused, unless [a gem it depends on](#libraries-from-another-gem) carries the library too, and the message says which run path was taken out. Build the gem so that its files reach the library through a run path relative to the file, such as `@loader_path/../vendor`.

## Linux: the glibc an app needs

A compiled file needs the glibc it was compiled against, or a newer one. Fledge's Linux runtimes run on glibc 2.28 and later, except the default runtime for ARM64, which needs 2.39 ([The oldest Linux an app runs on](../reference/platforms.md#the-oldest-linux-an-app-runs-on)). `fledge build` records in the app's `fledge.cfg` the newest glibc any compiled file needs. When a gem needs a newer glibc than the runtime, fledge warns, and the app runs only where glibc is that new.

To keep an app running on older distributions:

- For a gem compiled from source, [compile it on another computer](#compile-for-another-platform). It then needs glibc 2.28 at most.
- Or build on a Linux with an older glibc, such as AlmaLinux 8, whose glibc is 2.28. For the default runtime on ARM64, the oldest is AlmaLinux 10, whose glibc is 2.39, since the runtime's Ruby compiles the gem and doesn't start on an older one.
- For a precompiled gem, lock a build for an older glibc if the gem has one, or compile it from source on an old-glibc Linux, with `force_ruby_platform: true` on its line in the `Gemfile`.

A `.deb` and an `.rpm` depend on the glibc the build recorded.

## Linux: the libstdc++ an app needs

A gem with a C++ extension needs the C++ standard library, `libstdc++.so.6`, of the computer where the app runs. Every Linux has it, so `fledge.kdl` need not list it. Its version differs. A compiled file needs the `GLIBCXX` and `CXXABI` symbol versions of the libstdc++ symbols it uses, and the code and the GCC that compiled it decide which those are: a file that uses `std::map` and `std::string` needs `GLIBCXX_3.4.21` when GCC 8.5 compiles it, and when GCC 13.3 does. A file that calls `std::to_chars` on a `double` needs `GLIBCXX_3.4.29` when GCC 13.3 or 15.2 compiles it.

A Linux with glibc 2.28 can have a libstdc++ no newer than `GLIBCXX_3.4.24` and `CXXABI_1.3.11` (openEuler 20.03's, from GCC 7.3; Debian 10 and AlmaLinux 8 have `GLIBCXX_3.4.25`). One with glibc 2.39, the oldest for the default runtime on ARM64, has `GLIBCXX_3.4.33` and `CXXABI_1.3.15`. When a compiled file needs a newer one, fledge warns, naming the gem, the file, and the version. A gem can need it with no newer glibc, so this warning can come alone. This extension calls `std::to_chars` on a `double`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge build
fledge build: warning: census 1.0.0's lib/census/census.so needs GLIBCXX_3.4.29 of libstdc++, so the app for x86_64-linux may not start on a Linux with glibc 2.28, the oldest Fledge's runtime runs on, where libstdc++ may have no newer than GLIBCXX_3.4.24 and CXXABI_1.3.11. Fledge compiled it on this computer: build the app on AlmaLinux 8 with its gcc-toolset compiler, such as gcc-toolset-14-gcc-c++, to lower that.
```
<!-- SPDX-SnippetEnd -->

On a Linux whose libstdc++ is older, the app fails when its Ruby requires the gem, with `version 'GLIBCXX_3.4.29' not found`.

To keep an app running there, on x86-64 or on ARM64's opt-in runtime, build it on AlmaLinux 8 with the compiler of one of its gcc-toolsets. AlmaLinux 8's own GCC is 8.5, which compiles no `std::to_chars` for a `double` (`no matching function for call to 'to_chars(char [64], char*, double)'`), so install a toolset's and enable it before the build:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ dnf install gcc-toolset-14-gcc-c++
$ source /opt/rh/gcc-toolset-14/enable
$ fledge build
```
<!-- SPDX-SnippetEnd -->

With `gcc-toolset-14`, the same extension needs no `GLIBCXX` version at all, fledge prints no warning, and the app runs on AlmaLinux 8, Debian 10, and openEuler 20.03. For a precompiled gem, have Bundler compile it from its source there, with `force_ruby_platform: true` on its line in the `Gemfile`.

fledge records the newest glibc a build needs, and a `.deb` depends on it. It records no libstdc++ version, so a `.deb` depends on none. An `.rpm` depends on the newest version that a compiled file of the app's needs, so `dnf` refuses it on a system that lacks it, and names it.

## Linux: libraries from the distribution

fledge refuses a gem whose compiled file needs a library that neither every Linux distribution, nor Fledge's runtime, nor the gem itself, nor [a gem it depends on](#libraries-from-another-gem) provides, since the app could not load it on another computer. When every computer the app goes to gets that library from its distribution, such as GTK for a desktop app, list it:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
linux {
    system-libraries "libgtk-3.so.0"
}
```
<!-- SPDX-SnippetEnd -->

Write each library's name as it appears in the gem's compiled file, which the refusal shows. The app then checks for each listed library when it starts, before Ruby does, and when a computer lacks one, says which one to install from the distribution's packages, and exits with status 72. A `.deb` and an `.rpm` depend on the package that provides each.

Libraries a program opens itself, with Fiddle or FFI, appear in no compiled file, so fledge cannot find them. Name the packages that provide them in `deb-depends`, so that a `.deb` installs them, and in `rpm-depends`, by the names of Fedora's packages, for an `.rpm`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
linux {
    deb-depends "libadwaita-1-0 (>= 1.4)"
    rpm-depends "libadwaita >= 1.4"
}
```
<!-- SPDX-SnippetEnd -->

The same goes for GObject introspection data that a gem such as `gtk4` reads while the app runs: list it in `system-typelibs`, and the app checks for it at start.

## Linux with musl

Build an `x86_64-linux-musl` or `aarch64-linux-musl` app on a Linux with musl on that processor, such as an Alpine container, or [on a Mac, Windows, or a Linux with glibc](#compile-for-another-platform). fledge counts on a Linux with musl for musl's C library and zlib alone, as Python's musllinux wheels do, so of the system's libraries, a gem's compiled file may need only those two and those that `system-libraries` lists.

The app runs on musl 1.2.5 and later, which Alpine 3.20 has. A gem that you compile on a newer Alpine can call a function that only that Alpine's musl has, and `fledge build` doesn't check for that. For an app that runs on Alpine 3.20, compile its gems there, or [on a Mac, Windows, or a Linux with glibc](#compile-for-another-platform), which compiles against an older musl.

A gem published compiled for `x86_64-linux` or `aarch64-linux` was built for glibc. RubyGems installs it on musl when the gem has no build for musl, and fledge refuses it, naming the library of glibc it needs. Use the gem's build for musl Linux, or have Bundler compile the gem from its source, with `force_ruby_platform: true` on its line in the `Gemfile`.

A C++ extension that fledge compiles on musl runs on a Linux with musl that lacks GCC's `libstdc++.so.6`, which Alpine installs only with a package of its own: fledge links GCC's static C++ runtime into it, from the `libstdc++.a` of your compiler.

A Rust extension that fledge compiles on musl runs on a Linux with musl that lacks GCC's `libgcc_s.so.1`, which Alpine also installs with a package of its own: fledge links GCC's static unwinder into it, from the `libgcc_eh.a` and `libgcc.a` of your compiler, which Alpine's `gcc` package installs.

A gem can also carry a Rust library that fledge didn't compile. `ferro-std`, which `ferro-kdl` depends on, carries the shared standard library of the Rust that compiled it (`libstd-*.so`), and that library needs `libgcc_s.so.1`. fledge refuses such a gem, naming the library, until you list `libgcc_s.so.1`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
linux {
    system-libraries "libgcc_s.so.1"
}
```
<!-- SPDX-SnippetEnd -->

On a Linux with musl that lacks the library, the app says so when it starts, and exits with status 72. On Alpine, install it with `apk add libgcc`.

The entry can stay in `fledge.kdl` when you build the app for Linux with glibc. Every Linux with glibc has `libgcc_s.so.1`, so that build passes over the entry, and its app is the same as without it. [`linux`](../reference/fledge-kdl.md#linux) says which entries a build for glibc passes over.

## macOS: the oldest macOS

Fledge's macOS apps run on macOS 26.0 and later. fledge compiles gems with `MACOSX_DEPLOYMENT_TARGET=26.0`, and refuses a compiled file that needs a newer macOS, naming the file, whether fledge compiled it or the gem came with it.

When the file came with the gem, use a version of the gem whose file runs on macOS 26.0. For a gem published compiled, you can instead have Bundler compile it from its source, with `force_ruby_platform: true` on its line in the `Gemfile`.

When the gem uses what only a newer macOS has, say that your app needs it, with the line the refusal gives:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
macos {
    minimum-version "27.0"
}
```
<!-- SPDX-SnippetEnd -->

fledge then compiles gems for that version, and people with an older Mac can't run the app ([`macos`](../reference/fledge-kdl.md#macos)). When the app has no need of the newer macOS and fledge compiled the file, the gem's `extconf.rb` usually sets a deployment target of its own; take that out.

## macOS: libraries from this computer

A gem compiled on your Mac may link a library you installed, such as one from Homebrew. fledge refuses it until you accept shipping the library, and then the app contains a copy:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
accept-additional-license-obligations {
    libraries "libSDL3.0.dylib"
}
```
<!-- SPDX-SnippetEnd -->

fledge copies each listed library into the app's `lib/shipped`, and points every file that loads it at the copy. When a shipped library loads another one, fledge names it, and you list it too. A Windows DLL or a Linux shared library is refused there, since `libraries` takes macOS's alone.

> [!WARNING]
> fledge doesn't know a library's license. Read the license of each one you list, and comply with it.

## Windows: the DLLs that a gem's extension needs

When a gem's extension needs a DLL, where Windows looks for it depends on the Ruby:

| Ruby | Besides System32 and Ruby's own folder, Windows looks in |
| - | - |
| RubyInstaller's, under `ruby main.rb` | the folders that a gem adds with `RubyInstaller::Runtime.add_dll_directory`, and those that `RUBY_DLL_PATH` lists when Ruby starts, but not those in `PATH` ([RubyInstaller's guide](https://github.com/oneclick/rubyinstaller2/wiki/For-gem-developers#user-content-dll-loading)) |
| another, such as Outfit's, under `ruby main.rb` | the folders in `PATH`, those that a gem adds to it among them |
| the app's | the folders that your program or a gem adds with Windows' `AddDllDirectory`, but not those in `PATH` |

An app's Ruby doesn't define `RubyInstaller`, and Windows doesn't search `PATH` for it, so that no other program's DLL gets into the app. Windows doesn't look beside the extension either.

> [!WARNING]
> `fledge build` accepts a gem when the gem, or one it depends on, carries the DLL its extension needs, and doesn't check that Ruby code loads the DLL. When the gems only add a folder to `PATH`, the app stops as it requires the first of them, with a `LoadError` that says `126: The specified module could not be found.`

fledge refuses a gem when every DLL with the name that its extension needs is for another Ruby, whether the gem carries it or one it depends on does. Use a version of the gem that has the DLL for your app's Ruby. When the gem also has an extension of the same name that your app's Ruby can load, fledge doesn't check the one that can't.

fledge warns when a gem needs a DLL that another gem carries, other than that gem's extension. Here the extension of the gem `census` needs `tally.dll` of the gem `tally`, which it depends on, and `households.dll`, which `census` carries:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge build
fledge build: warning: The app's gems need these DLLs, which Windows finds only once Ruby code has loaded them: tally.dll of tally, households.dll of census. Some gems load their DLLs themselves, and Fledge can't tell whether these do. To find out, start the app on Windows and have it require all its gems. If it stops with a LoadError that says "126: The specified module could not be found.", a DLL wasn't loaded in time. Otherwise you have nothing to do. To load a DLL in time, see https://github.com/setdef/Fledge/blob/trunk/docs/how-to/native-gems.md#windows-the-dlls-that-a-gems-extension-needs
```
<!-- SPDX-SnippetEnd -->

The warning lists every DLL that has to be loaded for such a gem, the gem's own among them, each after the DLLs that it needs. It leaves out the extension of a gem that another depends on, such as `tally.so`, and the DLLs that only that extension needs: Ruby loads the extension when your gem or program requires `tally`. It leaves out a gem that needs only DLLs of its own, since fledge can't tell whether the gem loads them. It also leaves out what a gem's program needs, such as an `.exe`, because Ruby can't load a DLL for another process. It can list a DLL that only such a program's DLL needs, since fledge can't tell which process loads that one.

### Find out whether the gems load their DLLs

The warning doesn't mean that something is wrong. fledge can't tell whether a gem's Ruby loads its DLLs, so it warns of a gem that does too. Ferro's gems, such as `ferro-kdl`, load theirs from `ferro-std` 0.1.2 on. Earlier versions only add their folders to `PATH`, and an app with one of them stops.

1. Start the app on Windows.
2. Have it require all its gems. When your program requires a gem only for some feature, use that feature.

If a DLL wasn't loaded, the app stops with a `LoadError` that says `126: The specified module could not be found.` Otherwise you have nothing to do, though each build prints the warning. Look again when you update the gems.

A windowed app has no console to show the error in. Start it in a Command Prompt with its errors written to a file:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```bat
"Cool App.exe" 2> errors.txt
```
<!-- SPDX-SnippetEnd -->

### Load a DLL in time

Windows gives an extension a DLL that's already loaded under the name it needs, so load the DLL by its absolute path first. This works under `ruby main.rb` too.

### In a gem you write

Load each DLL that your gem carries before your extension. Here `census` carries `tally.dll` beside its extension:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
# lib/census.rb

# Wrong: in an app, Windows doesn't search PATH.
# ENV["PATH"] = "#{File.expand_path("census", __dir__)};#{ENV["PATH"]}"

# Right: Windows finds the DLL among those already loaded.
if Gem.win_platform?
  require "fiddle"
  Fiddle.dlopen(File.expand_path("census/tally.dll", __dir__))
end

require "census/census"
```
<!-- SPDX-SnippetEnd -->

Fiddle is a gem that Ruby carries, so list it in the gemspec with `spec.add_dependency "fiddle"`. When the DLL needs another DLL, load that one before it.

When another gem carries the DLL, that gem has to load it so, and yours has to require that gem before your extension. When the DLL is that gem's extension, such as `tally.so`, Ruby loads it by its path as your gem requires `tally`.

### In an app that uses such a gem

When the gems don't load their DLLs by path, load them in your program before you require a gem, and add `gem "fiddle"` to your `Gemfile`. Here `tally` and `census` each carry a DLL:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
# main.rb
if Gem.win_platform?
  require "fiddle"
  # Each DLL after the DLLs that it needs.
  [
    ["tally", "lib/tally/tally.dll"],
    ["census", "lib/census/households.dll"],
  ].each do |name, dll|
    folder = Gem::Specification.find_by_name(name).full_gem_path
    Fiddle.dlopen(File.join(folder, dll))
  end
end

require "census"
```
<!-- SPDX-SnippetEnd -->

List every DLL that fledge's warning lists, in the same order. Add those of a gem that needs only DLLs of its own and doesn't load them by path, which the warning leaves out. When a DLL comes before one it needs, `Fiddle.dlopen` raises a `Fiddle::DLError` that says `No such file or directory`, though the file is there. Some gems have a folder of files for each version of Ruby, such as `lib/tally/4.1.0`. Take the DLLs in the one for your app's Ruby.

## Windows: the C++ runtime of a precompiled gem

A C++ extension that fledge compiles on Windows runs on a computer without MSYS2: on x64, fledge links GCC's C++ runtime into it, and on ARM64, the app contains LLVM's.

A gem that arrives compiled for x64 Windows may need GCC's runtime as DLLs (`libstdc++-6.dll`, `libgcc_s_seh-1.dll`, `libwinpthread-1.dll`), which only MSYS2 has. Such a gem works under `bundle exec` on your computer, and fledge refuses it, naming the DLLs. Have fledge compile the gem from its source instead, with `force_ruby_platform: true` on its line in the `Gemfile`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
gem "census", force_ruby_platform: true
```
<!-- SPDX-SnippetEnd -->

Run `fledge bundle install`, so that `Gemfile.lock` locks the gem's source, and build the app again.

fledge refuses a gem that it compiled when the gem's build links those DLLs anyway, as one that runs CMake can. fledge puts GCC's static libraries in the folder `RbConfig::CONFIG["libdir"]`, where a build that `create_makefile` writes looks first. Have the gem's build search that folder, or link GCC's runtime statically.

## Windows: Microsoft's Visual C++ runtime

A gem's DLL built with Microsoft's compiler may need the Visual C++ runtime (`vcruntime140.dll`, `msvcp140.dll`), which Windows does not include. fledge refuses such a gem until `fledge.kdl` says how the app comes by the runtime. To have the setup program download it:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
windows {
    visual-c-runtime central
}
```
<!-- SPDX-SnippetEnd -->

`central` ships none. The app checks for each DLL at start, and when one is missing, names it and says where to download Microsoft's Visual C++ Redistributable. The setup program installs the Redistributable when it is missing.

To copy the DLLs from your computer's System32 into the app instead, accept it. They are under the [Microsoft Software License Terms](https://visualstudio.microsoft.com/license-terms/), for licensed Visual Studio users. Read that license, and comply with it:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
accept-additional-license-obligations {
    visual-c-runtime
}
```
<!-- SPDX-SnippetEnd -->

Writing both is refused.

A gem built so that it links the runtime statically (`/MT`) needs neither.

## Windows on ARM64: sqlite3 doesn't compile

The `sqlite3` gem doesn't compile on Windows on ARM64 (`aarch64-mingw-ucrt`), so `fledge build` can't build an app there whose `Gemfile.lock` locks it. Build the app for ARM64 Windows on another computer, where the gem compiles, with `fledge build --target aarch64-mingw-ucrt` ([Compile for another platform](#compile-for-another-platform)). Its build needs `pkg-config` there.

`sqlite3` publishes no build for `aarch64-mingw-ucrt`, so a lockfile locks its source, which compiles SQLite through `mini_portile2`. `mini_portile2` reads the target's name from the compiler and gives it to SQLite's `configure` as `--host`. On Windows on ARM64 that name is `aarch64-w64-windows-gnu`, which `configure` rejects. `gem install sqlite3` fails the same way on RubyInstaller's ARM64 Ruby, and fledge compiles a source gem as `gem install` does, so the fault is in the `sqlite3` and `mini_portile2` gems, through `sqlite3` 2.10.2 and `mini_portile2` 2.8.9.

## Gems on a phone

A phone's app takes every gem's source build. fledge compiles the extensions an `extconf.rb` or a Rakefile builds, including Rust extensions through `rb_sys`, for each phone target: on Android each is a native library of the app; on iOS each is a framework of the app. [Build for iPhone and Android](phones.md) covers it.

## What fledge doesn't judge

fledge checks whether each compiled file can load where the app goes, and nothing about a gem's license: the gems your app depends on are yours to choose, and their licenses yours to comply with. A compiled extension can contain libraries under licenses other than the gem's: see [Include the notices of your app's gems](gem-notices.md).
