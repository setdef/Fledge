# Write a gem that apps can ship

People put your gem in apps that they build with Fledge, and hand those apps to people who have neither Ruby nor a compiler. A gem in Ruby alone needs nothing for that. This guide is for the author of a gem that has an extension, or that carries a compiled library or program. First you try the gem in an app. Each section after that is for one kind of gem, and stands alone, so read those that fit yours.

If you build an app, and one of its gems was refused, start with [Ship gems with C extensions](native-gems.md#find-what-the-build-said).

## Try your gem in an app

Here the gem is `census`, and the app is a folder beside it, `census_app`. Its `Gemfile` takes the gem from your working copy:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
source "https://rubygems.org"

gem "census", path: "../census"
```
<!-- SPDX-SnippetEnd -->

Its `main.rb` requires the gem, and calls what the extension or the library does:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
require "census"

puts Census.count(%w[Ada Grace])
```
<!-- SPDX-SnippetEnd -->

Lock the gems, build the app, and run it. On x86-64 Linux:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge bundle lock
$ fledge build
$ ./dist/CensusApp-x86_64-linux/CensusApp
2
```
<!-- SPDX-SnippetEnd -->

`fledge build` compiles the gem as `gem install` does, and checks that each compiled file can load on a computer other than yours. When one can't, it says which, why, and what to change. Then [build the app for the other platforms](every-platform.md) that your gem is for, and [run it on a phone](phones.md#run-a-program-on-the-simulator-or-an-emulator). fledge can't see whether your gem's Ruby finds its files in an app, so run each app on its own system.

## Find your gem's files from `__dir__`

An app's gems are in the app's folder, which a person can move. Have your Ruby find a file from `__dir__`, and not by a path that the gem's build recorded, which leads nowhere on another computer. An app also lacks some files that the build writes for itself, such as `Makefile` and `mkmf.log`. When your gem reads what its build wrote, have `extconf.rb` write it [under another name](../reference/differences.md#what-a-gems-build-writes-for-itself).

## Choose by the platform that the gem compiles for

fledge compiles gems for platforms other than the computer's, such as for Windows on a Mac. In such a build, these answer for the platform, so an `extconf.rb` or a Rakefile that goes by them chooses the right sources and flags:

| In the gem's build | What it is |
| - | - |
| `RUBY_PLATFORM`, `Ruby::PLATFORM`, `RbConfig::CONFIG["arch"]` | the platform that the gem compiles for |
| `CROSS_COMPILING` | the computer's platform, or `nil` when the gem compiles for the computer's platform |
| `RUBY_DESCRIPTION`, `File::ALT_SEPARATOR` | the computer's |

The programs that the build starts run on the computer. Choose how to start one by the computer's platform, which is `CROSS_COMPILING || RUBY_PLATFORM` in every build:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
# Wrong: in a build for Windows on a Mac, this starts cmd on the Mac.
# script = RUBY_PLATFORM.match?(/mingw|mswin/) ? ["cmd", "/c", "generate.bat"] : ["sh", "generate.sh"]

# Right: this goes by the computer that the script runs on.
computer = CROSS_COMPILING || RUBY_PLATFORM
script = computer.match?(/mingw|mswin/) ? ["cmd", "/c", "generate.bat"] : ["sh", "generate.sh"]
system(*script, exception: true)
```
<!-- SPDX-SnippetEnd -->

Windows can't start a script such as a library's `configure` by its path. When Ruby in a build on Windows starts a file that way, and its first line has `sh`, `bash`, or `dash` as its interpreter, fledge starts it with `sh`.

## Know which phone the gem compiles for

A phone's app takes your gem's source, which fledge compiles once for each of these:

| Compiling for | `RbConfig::CONFIG["arch"]` and `RUBY_PLATFORM` | In C |
| - | - | - |
| Android's `arm64-v8a` | `aarch64-linux-android` | `__ANDROID__` is defined |
| Android's `x86_64` | `x86_64-linux-android` | `__ANDROID__` is defined |
| an iPhone | `arm64-darwin`, as on a Mac | `TARGET_OS_IOS` is 1 |
| the Simulator | `arm64-darwin`, as on a Mac | `TARGET_OS_IOS` and `TARGET_OS_SIMULATOR` are 1 |

For many gems, it's enough that the C code can tell. Android's compiler defines `__ANDROID__`. The other two come from `<TargetConditionals.h>`, which only Apple's systems have, so include it under `#ifdef __APPLE__`. On a Mac, both are 0.

An `extconf.rb` needs to know when it chooses between libraries compiled for each phone, for example. Put this file beside it, and require it:

[`examples/phone_extension/phone.rb`](../../examples/phone_extension/phone.rb)

Its method `phone` returns `"iphone"`, `"simulator"`, `"arm64-v8a"`, `"x86_64"`, or, on a desktop, `nil`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
require "mkmf"
require_relative "phone"

$LDFLAGS << " -L#{File.join(__dir__, "libs", phone)}" if phone
create_makefile("census/census")
```
<!-- SPDX-SnippetEnd -->

Don't look for the phone in the compiler's command, `RbConfig::CONFIG["CC"]`: its options can change from one version of Fledge to the next.

## Leave out what iOS doesn't have

iOS doesn't let an app start another program, so C code can't call `system()` there, among other functions. A gem whose C code calls one doesn't compile for iOS, and fledge says which function it was. Leave the call out where `TARGET_OS_IOS` is 1. If a library of somebody else's makes the call, give your `extconf.rb` an option that leaves that code out, and name the option in your README, so that the developer of an app can [set it](phones.md#a-gem-that-calls-what-ios-doesnt-have).

## List the packages that compiling takes on Windows

On Windows, a gem compiles against the C libraries of MSYS2, which has them in packages. List the packages that your gem takes in its gemspec, each with a space before the next:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
# Without the prefix for the computer: on x64, MSYS2's mingw-w64-ucrt-x86_64-libusb.
spec.metadata["msys2_mingw_dependencies"] = "libusb>=1.0.21"
# Packages that have no such prefix.
spec.metadata["msys2_dependencies"] = "autoconf automake"
```
<!-- SPDX-SnippetEnd -->

RubyInstaller installs them when somebody installs your gem. fledge doesn't. When the gem can't be compiled, `fledge build` says which packages to install, and the command that does it.

## Use a library that another gem carries

Your extension can need a shared library that another gem carries, as `ferro-kdl`'s needs those of `ferro-std` and `ferro-rb_sys`. fledge accepts your gem when all of this is true:

- **Your gemspec lists the other gem** with `add_dependency`, or lists one that does. A gem that only the app lists doesn't count.
- **The library is for the app's platform,** and has the name that your file needs, as in this table.
- **An extension or a library needs it,** and not a program. A program such as an `.exe` runs in a process of its own, without the libraries that Ruby loaded. Carry a program's library in your gem where the program finds it, or link it statically.

| Platform | The library and your file |
| - | - |
| Linux with glibc | The library's SONAME is the name that your file needs. |
| Linux with musl | The library's file name is the name that your file needs, in the same case. |
| macOS | The library's install name is the name that your file needs, and it begins with `@rpath/`. |
| Windows | The DLL's file name is the name that your file needs, in any case. The DLL isn't for another Ruby: one that needs `x64-ucrt-ruby340.dll`, for example, can't load in an app on Ruby 4.1. |

When the other gem has a library of that name that doesn't fit, `fledge build` says what is wrong with it, and which of the two gems has to change.

Then see to it that the library is loaded before your extension is:

- **On Linux with glibc and on macOS,** require the other gem first, and have that gem load its library. The system's loader gives a loaded library to each file that needs its name, whichever folder it is in.
- **On Linux with musl,** the loader does that only for a library that it found itself, not for one that Ruby code opened by its path. Have an extension of the other gem need the library too, with a run path to the library's folder, such as `$ORIGIN`. Then require that gem first.
- **On Windows,** require the other gem first. Unless the DLL is that gem's extension, such as `tally.so`, which Ruby loads by its path, the other gem has to [load it by its path](#load-your-dlls-by-their-path).

> [!WARNING]
> fledge doesn't check how your gem's Ruby loads its files, or in which order. When your gem requires its extension first, `fledge build` succeeds, and the app stops with a `LoadError`.

## Load your DLLs by their path

For an app, Windows looks for the DLLs that an extension needs neither in the folders of `PATH` nor beside the extension. It takes one that is already loaded under that name. So load each DLL that your gem carries before your extension. This works under `ruby` too. Here `census` carries `tally.dll` beside its extension:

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

## Publish builds that run in apps

A gem's precompiled build works in an app only when its files run wherever the app does:

| Platform | What a build's files may need |
| - | - |
| Linux with glibc | glibc 2.28 at most, and [the libstdc++ of that time](../reference/platforms.md#the-oldest-linux-an-app-runs-on). With a newer one, the app runs on fewer systems, and `fledge build` warns its developer. |
| Linux with musl | musl's C library and zlib. Publish a build for musl, since one for glibc doesn't load there. |
| macOS | macOS 26.0 at most. |
| Windows | Windows' DLLs, and no compiler's runtime. Link GCC's (`libstdc++-6.dll`, `libgcc_s_seh-1.dll`, `libwinpthread-1.dll`) or Microsoft's (`/MT`) statically. |

Publish the gem's source beside the builds. A phone's app takes nothing else, and an app's developer falls back on it, with `force_ruby_platform: true` in the `Gemfile`, where a build doesn't fit.

An app's developer also has to pass on the notices of the libraries that your extension compiles in. [List those libraries and their licenses](gem-notices.md#find-what-a-gem-compiles-in) in a file of the gem, as Nokogiri does in `LICENSE-DEPENDENCIES.md`.
