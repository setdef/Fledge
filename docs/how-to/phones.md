# Build for iPhone and Android

A phone runs no program but the app its store installed, so a phone's app can't be a folder with Ruby beside it, as a desktop's is. fledge writes a project instead: an Xcode project for iOS and iPadOS, a Gradle project for Android, each holding Fledge's Ruby, your project, and its gems. You build, sign, and ship it with Xcode or Gradle, as any phone app is shipped. [Ruby on a phone](../explanation/phones.md) explains how the app's Ruby runs there.

## Before you start

The app needs an `identifier` in `fledge.kdl`: iOS's bundle identifier and Android's `applicationId`. For Android, each part of it begins with a letter and holds only letters, digits, and underscores.

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
name "Basket"
version "1.0.0"
identifier "com.example.Basket"
icon "icons/basket"
```
<!-- SPDX-SnippetEnd -->

A phone's app takes each gem's source build, so `Gemfile.lock` must lock the `ruby` platform:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge bundle lock --add-platform ruby
```
<!-- SPDX-SnippetEnd -->

Lock the platform of each computer that you develop on too, such as `fledge bundle lock --add-platform arm64-darwin x86_64-linux-gnu x64-mingw-ucrt`. Once a lockfile has `ruby`, Bundler installs a gem's `ruby` build on a computer whose platform the lockfile lacks. A tool that has a build for each platform, such as [an app that Fledge packaged as a gem](packages.md#on-a-platform-without-a-build), then stops `bundle install` there.

Each phone's project is written on a computer whose tools build it:

| Phone | Write the project on | And have |
| - | - | - |
| iOS and iPadOS | macOS, Linux, or Windows | Xcode 16 or later, on a Mac with Apple silicon, to build it |
| Android | a Mac with Apple silicon, x86-64 Linux, or x64 Windows | the Android SDK and a Java 17 or newer to build the project; the Android NDK to compile a gem's extension |

## Write the project

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge ios project
/Users/you/basket/dist/Basket-ios
```
<!-- SPDX-SnippetEnd -->

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge android project
/Users/you/basket/dist/Basket-android
```
<!-- SPDX-SnippetEnd -->

Each prints the project's folder.

### Write the iOS project on Linux or Windows

`fledge ios project` runs on Linux and Windows too, with nothing from Apple, for an app whose gems have no extension, or have been [compiled once on a Mac](compile-once-on-a-mac.md). fledge says on standard error what to do next: copy the folder to a Mac, and open `NAME.xcodeproj` in Xcode there. A zip, or a disk that can't keep symbolic links or executable permissions, is enough to copy it, unless your host holds a link. The build needs no executable permissions, and the project lists your app's symbolic links, which the build on the Mac makes again. A link that your host holds stays a link in the project, and a copy that can't keep links loses it.

On Windows, install [Git](https://git-scm.com) too for a project in a git repository: Windows keeps no symbolic link as a Mac does, so fledge takes your project's links, and those of a git or path gem, from git.

Two kinds of app need a Mac to write the project:

- **A gem with an extension that no Mac has compiled yet.** fledge refuses the project, and names each such gem and the command to run on a Mac, `fledge ios vendor`.
- **A host with a `project.yml`,** which [XcodeGen](https://github.com/yonaskolb/XcodeGen) reads. XcodeGen publishes a program for macOS alone, and has to be on `PATH`.

An iOS project holds `NAME.xcodeproj`; Ruby in `OutfittedRuby.xcframework`; Fledge's C in `FledgeRuby/`, which the project compiles into the framework `FledgeRuby`; your project and its gems under `fledge/`, with your gems' compiled libraries under `Libraries/`; and the host under `Host/`, with no signing set up. iOS loads compiled code only from an app's frameworks, so when Xcode builds the app, `fledge-frameworks.sh` makes one of each of Ruby's and your gems' libraries. An Android project holds `build.gradle`, the runtime under `libs/`, your project and its gems under `fledge/`, and `MainActivity.java` and the icons under `src/main/`; its debug build is signed with the Android SDK's debug key, and its release build is unsigned.

From there, it's the platform's workflow:

- **iOS:** open `dist/Basket-ios/Basket.xcodeproj` in Xcode on a Mac, choose your team under Signing & Capabilities, and run or archive the app. The app runs on iOS and iPadOS 15.0 and later, on iPhone and iPad.
- **Android:** build with the project's Gradle wrapper, `./gradlew assembleDebug` or `./gradlew bundleRelease` in `dist/Basket-android`, or open the folder in Android Studio. The app runs on Android 14 (API 34) and later.

The app holds your gems, whose licenses are yours to comply with, so [include their notices](gem-notices.md) before you submit it to a store.

> [!WARNING]
> fledge replaces the project folder each time it writes it. Don't edit the project in `dist`: put your changes in a host folder (see [Change the host](#change-the-host)), so that each build carries them.

For the icon, iOS takes one 1024-pixel PNG (`icons/basket-1024.png`) and Android five (`-48`, `-72`, `-96`, `-144`, and `-192`); see [Icon files](../reference/fledge-kdl.md#icon-files).

## Run a program on the Simulator or an emulator

`run` writes the project, builds a debug app, installs it, launches it, and prints what the program prints. It exits with the program's exit status, so it can run a test suite in CI:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge ios run test/phone.rb
```
<!-- SPDX-SnippetEnd -->

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge android run test/phone.rb
```
<!-- SPDX-SnippetEnd -->

The program you name takes the place of the app's main program, in a project under `dist/test`. `run` exits with 1 when it can't build or run the app, or when the program's status is outside 0 to 255.

The app gets the gems of your `Gemfile`'s default group alone ([Which gems ship](gem-sources.md#which-gems-ship)). When your tests need a gem of another group, such as `test`, ask for the group with `BUNDLE_WITH` for that run:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ BUNDLE_WITH=test fledge ios run test/phone.rb
```
<!-- SPDX-SnippetEnd -->

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ BUNDLE_WITH=test fledge android run test/phone.rb
```
<!-- SPDX-SnippetEnd -->

Without it, the build says `Leaving out the gem group test. If the app needs it, run fledge bundle config set --local with test, and build again.`, and the program stops at its `require` of the gem, with a `LoadError` such as `cannot load such file -- minitest/autorun`.

- **iOS:** boot one Simulator first, such as with `open -a Simulator`. With several booted, name the one to use with `--device UDID`, as `xcrun simctl list devices booted` lists them.
- **Android:** fledge runs `platform-tools/adb` from the SDK at the path in `ANDROID_HOME`, or in `ANDROID_SDK_ROOT` when `ANDROID_HOME` is unset. When neither is set, or that SDK has no `adb`, fledge runs the `adb` on `PATH`. It runs the program on the one device or emulator `adb devices` lists; with several, name one with `--device SERIAL`.

On a phone, what the program prints goes to the system's log. fledge reads it from there: on iOS, from the log entries of the app's subsystem, its identifier; on Android, from logcat lines tagged with the identifier.

## Gems with extensions

fledge compiles each gem's extension for the phone's processors (an iPhone and the Simulator; Android's `arm64-v8a` and `x86_64`). On Android each is a native library of the app, and on iOS each is a framework of the app; Ruby loads either from the path where a desktop has the extension's file. On iOS, a static library that an `extconf.rb` links from outside its gem, such as SDL3's for a game whose host calls SDL3 too, becomes a framework of its own, which the app and each extension that links the library share. It compiles what an `extconf.rb` builds (including an `extconf.rb` that runs CMake), what a Rakefile builds, and Rust extensions that build through `rb_sys`. A gem whose extension builds any other way is refused, with the gem named.

- **iOS:** Xcode's compilers do it, on the Mac. On Linux and Windows, fledge takes the extensions that `fledge ios vendor` [compiled on a Mac](compile-once-on-a-mac.md), and refuses to write the project of an app with any other gem that has one.
- **Android:** the NDK's do, on a Mac, x86-64 Linux, or x64 Windows. fledge takes the NDK at the path in `ANDROID_NDK_ROOT` or `ANDROID_NDK_HOME`, and stops with an error when that folder has no toolchain for this computer. With neither set, it takes the newest NDK in the `ndk` folders of the SDKs at the paths in `ANDROID_HOME` and `ANDROID_SDK_ROOT`, `~/Library/Android/sdk`, `~/Android/Sdk`, and, on Windows, `%LOCALAPPDATA%\Android\Sdk`. Fledge's Android runtime is built with NDK r30.
- **Android on Windows:** fledge runs the `make` on `PATH`, or else the NDK's, so you don't need MSYS2 unless a gem's build needs a shell: one that runs a shell command does, and so does any build in a folder with a space in its name. For those, install Git for Windows or MSYS2, and add its `usr\bin` folder to `PATH`. An `extconf.rb` that runs CMake needs CMake on `PATH`, and fledge has it write Makefiles, as it does elsewhere, unless `CMAKE_GENERATOR` names another generator. A Rust extension's build runs a shell, so it needs one of those two. A gem that a Rakefile builds can depend on a gem with an extension, as `llhttp-ffi` depends on `ffi` through `ffi-compiler`. The Rakefile runs on your computer, so fledge compiles `ffi` for your computer too, [with MSYS2](native-gems.md#compile-from-source), and Git for Windows isn't enough.
- **Rust:** install Rust's standard library for each target with `rustup target add aarch64-apple-ios aarch64-apple-ios-sim` or `rustup target add aarch64-linux-android x86_64-linux-android`.

A compiled library a gem carries for a desktop, such as a Linux `.so` or a macOS `.bundle`, cannot load on a phone, and fledge refuses the gem.

### A gem that builds a C library

Some gems carry a C library's source and compile it, as `sqlite3` does with SQLite. On a phone too, the app gets that library, at the version and with the features that the gem gives it on a desktop, and not the one in iOS or Android. A database that your Ruby opens with `sqlite3` takes the same SQL on a phone as on your computer.

Such a gem's build can need a tool that you have to install. `sqlite3`'s stops without `pkg-config`, which you install on a Mac with `brew install pkgconf`, and on Debian and Ubuntu with `sudo apt-get install pkgconf`. fledge has `pkg-config` find the libraries that the gem built, and none of your computer's, which no phone can load.

### A gem that needs to know the phone

Your gem's C code can tell as it compiles, which is all that many gems need. Android's compiler defines `__ANDROID__`. Apple's `<TargetConditionals.h>` defines `TARGET_OS_IOS`, which is 1 on iOS and 0 on a Mac, and `TARGET_OS_SIMULATOR`, which is 1 for the Simulator alone:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```c
#ifdef __APPLE__
#include <TargetConditionals.h>
#endif

#if defined(__ANDROID__)
#define PHONE "Android"
#elif TARGET_OS_SIMULATOR
#define PHONE "the Simulator"
#elif TARGET_OS_IOS
#define PHONE "an iPhone"
#else
#define PHONE "none"
#endif
```
<!-- SPDX-SnippetEnd -->

An `extconf.rb` needs to know when it chooses between libraries compiled for each phone, for example. fledge runs it once for each:

| Compiling for | `RbConfig::CONFIG["arch"]` and `RUBY_PLATFORM` |
| - | - |
| Android's `arm64-v8a` | `aarch64-linux-android` |
| Android's `x86_64` | `x86_64-linux-android` |
| an iPhone, or the Simulator | `arm64-darwin`, as on a Mac |

For iOS, have mkmf ask the compiler for Apple's macros:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
require "mkmf"

def apple?(macro)
  egrep_cpp(/^yes$/, "#include <TargetConditionals.h>\n#if #{macro}\nyes\n#endif\n")
end

phone =
  case RbConfig::CONFIG["arch"]
  when "aarch64-linux-android" then "arm64-v8a"
  when "x86_64-linux-android" then "x86_64"
  when /darwin/
    if apple?("TARGET_OS_SIMULATOR") then "simulator"
    elsif apple?("TARGET_OS_IOS") then "iphone"
    end
  end
```
<!-- SPDX-SnippetEnd -->

`phone` is `nil` on a desktop. [What a gem's build reads of the platform](native-gems.md#what-a-gems-build-reads-of-the-platform) lists what each platform constant is in a build, and says how to start a program from one. Don't look for the phone in the compiler's command, `RbConfig::CONFIG["CC"]`: its options can change from one version of Fledge to the next.

### A gem that calls what iOS doesn't have

iOS doesn't let an app start another program, so C code can't call `system()` there, among other functions. A gem whose C code calls one doesn't compile, and fledge says which it called:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge ios project
fledge ios project: compiling census 1.0.0's extension extconf.rb for ios-arm64 failed; the tools' output is above
fledge ios project: It calls system, which iOS doesn't have. If the gem has a build option that leaves that code out, set it with fledge bundle config set --local build.GEM, and run this again. Otherwise leave the gem out of the app's ios build, with platforms: in the Gemfile, or ask its author to support iOS.
```
<!-- SPDX-SnippetEnd -->

Look for the option in the gem's documentation. A build option holds for the project's desktop builds too.

## The main thread

On a phone, the app's Ruby runs on the process's main thread, as `ruby main.rb` runs on a desktop, whatever `kind` says. That is the thread UIKit and Android's views call back on, so a program that drives the platform's widgets can answer them. It also means a program that holds the main thread freezes its screen, as a native app does:

- iOS ends an app that has not started its interface, by calling `UIApplicationMain`, within 20 seconds of launch. A program that runs long, such as a test suite on an iPhone, starts the interface first and does its work on a Ruby thread.
- Android reports an app as not responding once an input event has waited 5 seconds.

The Simulator ends no program that holds the main thread, so `fledge ios run` runs a test suite of any length there.

## Draw the platform's widgets

Fledge gives your Ruby no bridge to Objective-C or Java: on a phone, as on a desktop, your Ruby is a Ruby program like any other. It reaches UIKit through the Objective-C runtime, and Android's views through JNI, with [Fiddle](https://github.com/ruby/fiddle), the gem Ruby bundles for calling C, or with a gem that does that for you. Add `fiddle` to the `Gemfile`, as for any program under `bundle exec` that uses it:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
gem "fiddle"
```
<!-- SPDX-SnippetEnd -->

## Change the host

The host is the native program in each project that starts Ruby: `Host/main.m` for iOS, and `MainActivity.java` for Android. To change it, or anything else in the project, such as `Info.plist`, the Android manifest, or a Gradle file, put your version in a folder of the project and name it in `fledge.kdl`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
ios {
    host "host/ios"
}
android {
    host "host/android"
}
```
<!-- SPDX-SnippetEnd -->

fledge copies what the folder holds over the project it writes: each file, folder, or link replaces what fledge has at the same path, or joins the project, and fledge prints which of its paths each replaced. It fills its `@@NAME@@` marks in your copies of the files it fills in its template. The host folder stays out of the app's files.

fledge keeps its part of each project in a file it writes into every project: `fledge-spec.yml` on iOS, and `fledge.gradle` on Android. Don't copy fledge's part into your host's `project.yml` or `build.gradle`: include `fledge-spec.yml` in `project.yml`, or apply `fledge.gradle` in `build.gradle`, and add only what your host needs, so that your host keeps building when a later fledge changes its part. See [ios](../reference/fledge-kdl.md#ios) and [android](../reference/fledge-kdl.md#android) for what each file holds.

When a host adds native libraries through its Gradle dependencies, list them in `host-libraries`, so that fledge accepts a gem's library that needs one; see [android](../reference/fledge-kdl.md#android).

> [!WARNING]
> An Android host's `build.gradle` must keep the `useLegacyPackaging = true` that `fledge.gradle` sets: don't set it to `false` after the `apply from: 'fledge.gradle'` line. Without it, Android installs none of the app's native libraries as files, and Ruby can't load its extensions. fledge refuses a host `build.gradle` that drops it.

### Use a host that a gem ships

A framework that draws the app itself, such as a game engine, can ship its host in its gem. Add the gem to the `Gemfile`, run `fledge bundle lock`, and name the gem with `gem=` beside the folder's path in the gem, which the framework's documentation says:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
ios {
    host "phone/ios" gem="cool_views"
}
android {
    host "phone/android" gem="cool_views"
}
```
<!-- SPDX-SnippetEnd -->

fledge takes the host from the version of the gem that `Gemfile.lock` locks, and says whose files replaced its own:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge android project
cool_views's phone/android replaces Fledge's build.gradle, src/main/java/org/setdef/fledge/host/MainActivity.java
/Users/you/basket/dist/Basket-android
```
<!-- SPDX-SnippetEnd -->

Don't copy the gem's host into your project: the copy stays as it was when you update the gem. See [A host in a gem](../reference/fledge-kdl.md#a-host-in-a-gem) for what fledge refuses.
