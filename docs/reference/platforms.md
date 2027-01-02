# Platforms

Fledge 0.37.12 builds apps for these platforms. `fledge build` builds for the computer it runs on. It can also [build an app for another platform](#build-for-another-platform) when none of its gems has to be compiled. When some have to be, `fledge build` [compiles them](../how-to/native-gems.md#compile-for-another-platform) for Windows and for Linux, and for a Mac app, a Mac [compiles them once](../how-to/compile-once-on-a-mac.md). Every other app is built on a computer of its platform. A phone's project is written on a desktop whose tools build it.

## Desktops

| Platform | System | The app runs on | Archive | Installers |
| - | - | - | - | - |
| `arm64-darwin` | macOS on Apple silicon | macOS 26.0 and later, or newer when the project's [`minimum-version`](fledge-kdl.md#macos) says so | `.tar.gz` | `dmg` |
| `x86_64-linux` | Linux on x86-64, with glibc | glibc 2.28 and later, or newer when a gem's compiled files need it | `.tar.gz` | `deb`, `rpm`, and `appimage` in a project that opts in |
| `aarch64-linux` | Linux on ARM64, with glibc | glibc 2.39 and later, or on the opt-in runtime 2.28 and later, or newer when a gem's compiled files need it | `.tar.gz` | `deb`, `rpm`, and `appimage` in a project that opts in |
| `x86_64-linux-musl` | Linux on x86-64, with musl, such as Alpine | Linux with musl 1.2.5 and later, as Alpine 3.20 has, or newer when a gem's compiled files need it | `.tar.gz` | `appimage` in a project that opts in |
| `aarch64-linux-musl` | Linux on ARM64, with musl, such as Alpine | Linux with musl 1.2.5 and later, as Alpine 3.20 has, or newer when a gem's compiled files need it | `.tar.gz` | `appimage` in a project that opts in |
| `x64-mingw-ucrt` | Windows on x64 | Windows 11 and later | `.zip` | `nsis`, `msix` |
| `aarch64-mingw-ucrt` | Windows on ARM64 | Windows 11 and later on ARM64 | `.zip` | `nsis`, `msix` |

### The oldest Linux an app runs on

The oldest Linux an app runs on depends on its platform and on the [runtime](fledge-kdl.md#opt-in-components) its project builds on:

| Platform | Runtime | glibc | Newest libstdc++ symbol versions it can count on | Such as |
| - | - | - | - | - |
| `x86_64-linux` | default and opt-in | 2.28 | `GLIBCXX_3.4.24` and `CXXABI_1.3.11` | Debian 10, Ubuntu 20.04, AlmaLinux 8 |
| `aarch64-linux` | default | 2.39 | `GLIBCXX_3.4.33` and `CXXABI_1.3.15` | Debian 13, Ubuntu 24.04, AlmaLinux 10 |
| `aarch64-linux` | opt-in | 2.28 | `GLIBCXX_3.4.24` and `CXXABI_1.3.11` | Debian 10, Ubuntu 20.04, AlmaLinux 8 |

On ARM64, an app on the default runtime doesn't start on Debian 12, Ubuntu 22.04, AlmaLinux 9, or anything older, and its message says which version of glibc isn't found, such as `GLIBC_2.38`. Every program contains a few instructions of the glibc it was linked against, and on ARM64 those of glibc 2.36 and older are under the LGPL with no exception for linking, which a default runtime must not contain. To ship to those systems, write [`opt-in-components` in `accept-additional-license-obligations`](fledge-kdl.md#accept-additional-license-obligations) in `fledge.kdl`, and read the licenses of [what it adds](licensing.md#components-that-only-an-opt-in-runtime-contains).

A gem's compiled file can need a newer glibc or libstdc++ than its runtime does. `fledge build` then warns, and the app needs the newer one: see [Ship gems with C extensions](../how-to/native-gems.md#linux-the-glibc-an-app-needs).

On Linux with musl, an app needs musl 1.2.5 or later, on either processor and either runtime. Alpine 3.20 and later have it. On Alpine 3.19 and older, the app doesn't start, and its message says which function isn't found: `statx: symbol not found`. A gem that you compile on a newer Alpine can need its newer musl, and `fledge build` doesn't warn you: see [Ship gems with C extensions](../how-to/native-gems.md#linux-with-musl).

The platform's name is the one RubyGems and Bundler use, and it ends every file a build writes: `greet-x86_64-linux.tar.gz`. A Mac with an Intel processor has no Fledge runtime, and neither does 32-bit Windows or Linux. On such a computer, `fledge build` stops and names its platform.

Fledge does not support Windows 10, whose support from Microsoft ended on October 14, 2025.

<a id="build-for-windows-or-linux-on-macos-or-linux"></a>

## Build for another platform

Give `fledge build` the app's platform with `--target`: `x64-mingw-ucrt` or `aarch64-mingw-ucrt` for Windows, one of the four Linux platforms of [the desktops](#desktops), or `arm64-darwin`. On Windows, `--sign` signs a Windows app for either processor, and on every computer, [`--sign-command` signs one with your own command](../how-to/signing.md#windows-apps-sign-with-your-own-command). For Windows on x64:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge bundle lock --add-platform x64-mingw-ucrt
$ fledge build --target x64-mingw-ucrt
```
<!-- SPDX-SnippetEnd -->

The first command is for a project with a `Gemfile`, whose `Gemfile.lock` must lock `ruby` or the app's platform. The second writes the app's folder, its archive, and the packages `fledge.kdl` asks for. Try the app on the system it is for before you hand it out. [Build your app for every platform](../how-to/every-platform.md) walks through building for several.

### Installers for another platform

The build writes a windowed Windows app's [setup program](fledge-kdl.md#installers), the same as a build on Windows writes, and its MSIX package, and a `.deb` and an `.rpm` for a Linux app, when `fledge.kdl` asks for them. On macOS and Linux it writes a Linux app's [AppImage](fledge-kdl.md#appimage-and-fuse) too, for a project that opts in, with your `mksquashfs` ([An AppImage built on macOS or another Linux](#an-appimage-built-on-macos-or-another-linux)). It can't write a disk image here, or an AppImage on Windows. When [`installers`](fledge-kdl.md#installers) lists one of them that the app's platform has, the build stops before it starts, and says where to build it. When one is only a default, the build leaves it out and says so. To get those, build on a computer of the app's platform: see [What each installer and signature takes](#what-each-installer-and-signature-takes).

### An AppImage built on macOS or another Linux

A build of a Linux app on a Mac, or on Linux for another processor or C library, writes the AppImage with the `mksquashfs` on your `PATH`: `brew install squashfs` on a Mac, `sudo apt install squashfs-tools` or `sudo dnf install squashfs-tools` on Linux. fledge downloads none, since `mksquashfs` is under the GPL. Without it, a build whose [`installers`](fledge-kdl.md#installers) lists `appimage` stops before it starts, and one that gets an AppImage by default leaves it out and says so.

You can't build an AppImage on Windows: its disks don't record which files are executable, so the programs in an image packed there don't run.

### A Windows app built on macOS or Linux

On macOS and Linux, NSIS's compiler, `makensis`, writes the setup program. Fledge publishes a build of it with each release, and the first build of a windowed Windows app downloads it, less than 2 MB, as fledge downloads a runtime: it says what it downloads and from where, checks its SHA-256, and keeps it in the cache. You install nothing. A computer that can't reach GitHub takes it from [the folder or mirror that holds its runtimes](../how-to/runtimes.md#makensis-for-a-windows-app). A build that can't get it stops before it writes the app. To build an app with no setup program, write [`installers`](fledge-kdl.md#installers) without `nsis`.

Unless a command of yours signed the setup program, the build says that it isn't signed. Windows then says that it protected the PC of a person who downloads it, and runs the setup program only after they choose **More info** and **Run anyway**. To sign it, give the build [`--sign-command`](../how-to/signing.md#windows-apps-sign-with-your-own-command).

Unless the build signed the MSIX package, it says that it isn't signed, and a person can't install it by opening it. To sign it, give the build [`--sign-command`](../how-to/signing.md#windows-apps-sign-with-your-own-command). The Microsoft Store signs the packages it takes: see [What signing doesn't do](../how-to/signing.md#what-signing-doesnt-do).

### A Mac app built on Linux or Windows

A windowed Mac app is a bundle that macOS opens only when it is sealed: signed with a list of the hash of each of its files. On Linux or Windows, fledge seals it ad hoc with [rcodesign](https://github.com/indygreg/apple-platform-rs), and neither runs nor needs any of Apple's software. The first such build downloads rcodesign from its project's release, about 11 MB, saying what it downloads and from where, checks its SHA-256, and keeps it in the cache. It runs rcodesign once before it writes the app, and stops, saying what is left to do, when it can't get or run it. On Windows, rcodesign needs Microsoft's [Visual C++ Redistributable for x64](https://aka.ms/vc14/vc_redist.x64.exe), which not every computer has. A computer that can't reach GitHub takes it from [the folder or mirror that holds its runtimes](../how-to/runtimes.md#rcodesign-for-a-mac-app). rcodesign has no build for ARM64 Windows, where fledge runs the x64 one, which Windows 11 emulates.

A Mac app built on Linux or Windows is signed ad hoc, and the person who downloads it sees that:

- **A windowed app:** macOS says that Apple could not verify it is free of malware, and opens it only after they choose **Open Anyway** in System Settings, under Privacy & Security.
- **A console app downloaded in a web browser:** macOS ends the program before it prints anything, until they run `xattr -dr com.apple.quarantine` on the app's folder.

### What stops a build for another platform

A gem ships when it is Ruby alone or `Gemfile.lock` locks a build of it for the app's platform, and `fledge build` checks that build's compiled files as a build on that platform does. A Mac app also gets the gems that [`fledge vendor`](../how-to/compile-once-on-a-mac.md) compiled on a Mac, and `fledge build` [compiles a gem's extension](../how-to/native-gems.md#compile-for-another-platform) for a Windows or a Linux app. The build stops, before it compiles anything, when any other gem has an extension to compile, and names each one. It also stops for each of these:

- `--notarize`;
- `--provisioning-profile`;
- `--sign`, unless a Windows computer builds a Windows app;
- `--sign-command`, unless the app is for Windows;
- for a Mac app, macOS `libraries` in `accept-additional-license-obligations`;
- `FLEDGE_SIGN_COMMAND`, for a macOS or Linux app: unset it to build an unsigned app;
- [`packages`](fledge-kdl.md#packages), when a Windows computer builds a macOS or Linux app;
- [`build-tools`](fledge-kdl.md#build-tools);
- [`visual-c-runtime`](fledge-kdl.md#accept-additional-license-obligations) in `accept-additional-license-obligations`, which copies Microsoft's DLLs from the computer that builds. `windows { visual-c-runtime central }` works.

### How an app built elsewhere differs

The app holds the same files, by path, bytes, and mode, as one built on its own platform, but for these:

- Your `Gemfile` and gemspecs are evaluated on the computer that builds. A condition such as `Gem.win_platform?` in one of them answers for that computer. Use Bundler's `platforms:` for a gem only one system needs, which `fledge build` judges by the app's platform.
- A Mac app built on Linux or Windows is signed ad hoc, and can't be signed with your identity or notarized there. In a windowed one, rcodesign signs the program in `Contents/MacOS` and seals the bundle, so that program's signature differs from the one `codesign` writes on a Mac. `_CodeSignature/CodeResources` differs too when a symbolic link of yours is in a `.lproj` folder, which `codesign` marks as one the app can lack.
- A Windows computer keeps neither executable files nor, for most accounts, symbolic links. In a macOS or Linux app it builds, a file of your project, or of a git or path gem, is executable or a link when git records it so, and a file git doesn't track is neither. To mark a script executable, run `git update-index --chmod=+x FILE`. Hand people the archive, which holds the links and the executable files: the folder on Windows lacks them.
- Your project's files ship as your checkout has them, line endings included.
- A gem compiled on another computer is compiled with llvm-mingw's Clang, and one compiled on its own platform with that computer's compiler. Its file differs, and so can [what it does](../how-to/native-gems.md#how-such-a-gem-differs).
- A Mac's disk usually can't keep two files whose names differ only by case, which a Linux app can hold.

## What each installer and signature takes

| Installer or signature | The computer that builds | What it takes there |
| - | - | - |
| `.deb` | any | nothing to install; `dpkg-shlibdeps`, from dpkg-dev, for the packages of `system-libraries` |
| `.rpm` | any | nothing to install |
| setup program (`nsis`) | any | nothing to install |
| `.msix` | any | nothing to install |
| AppImage | macOS or Linux | `mksquashfs`, from squashfs-tools |
| `.dmg` | a Mac | nothing to install, since macOS has `hdiutil` |
| `--sign` for a Mac app | a Mac | Xcode's command line tools, and your certificate |
| `--notarize` | a Mac | Xcode's command line tools, and your Apple credentials |
| `--provisioning-profile` | a Mac | what `--sign` takes, and a profile from Apple's developer site |
| `--sign` for a Windows app | Windows | the Windows SDK's `signtool`, and your certificate |
| `--sign-command` for a Windows app | any | your command, and what it runs |

fledge doesn't sign a Linux app. You can [sign an `.rpm`](../how-to/install-a-console-app.md#an-rpm-that-nobody-signed) once it is written. Only Apple's software is known to write a `.dmg` that every Mac opens, so a Mac app built elsewhere comes as its archive.

## Phones

| Phone | The app runs on | Processors | Project written on |
| - | - | - | - |
| `ios` | iOS and iPadOS 15.0 and later, on iPhone and iPad | the device's arm64, and the Simulator's on Apple silicon | any [desktop](#desktops); built on `arm64-darwin` |
| `android` | Android 14 (API 34) and later; the project targets API 36 | `arm64-v8a` and `x86_64` | `arm64-darwin`, `x86_64-linux`, `x64-mingw-ucrt` |

## Ruby

Every runtime of Fledge 0.37.12 is a Ruby 4.1, built from one revision of Ruby's source, which `RUBY_DESCRIPTION` gives: Ruby's newest release. Each runtime carries Ruby's default gems and its bundled gems, as `ruby` from a Ruby install has them. A project can choose another release of the same line with [`ruby`](fledge-kdl.md#ruby).

A `ruby` line in your `Gemfile` must accept the runtime's Ruby. `Gemfile.lock` must lock `ruby` or the platform you build on (`fledge bundle lock --add-platform`); on a Mac, the same platform under another Darwin version counts too.

[Installed as an app](../how-to/install-fledge.md), `fledge` runs on the Ruby of its release's runtimes, which it carries.

## What the computer that builds needs

A project with a `Gemfile` needs Ruby and Bundler to lock its gems, since a build ships what `Gemfile.lock` locks. Beyond those, a build runs the tools of the system it runs on. fledge names the tool it could not run, and how to install it.

### Every desktop

- `tar`, which macOS, Linux, and Windows 11 have, to unpack runtimes and pack archives.
- `git` on `PATH`, for a gem the `Gemfile` takes from git, and for a project in a git repository or with a `.gitignore`, since fledge asks git [what to leave out](built-app.md#the-projects-files).
- A C compiler, for a gem compiled from source: see [Ship gems with C extensions](../how-to/native-gems.md).
- The network the first time, to download the runtime and gems, unless you [build without reaching GitHub](../how-to/runtimes.md).

### macOS

Xcode's command line tools (`xcode-select --install`): `codesign` signs, `hdiutil` and `ditto` make the disk image, and `notarytool` and `stapler` notarize.

### Linux

- To compile a gem for another platform, glibc 2.34 or later, `make`, `xz`, and the libraries `libz.so.1`, `libzstd.so.1`, and `libstdc++.so.6`: see [Compile for another platform](../how-to/native-gems.md#compile-for-another-platform).
- `mksquashfs` 4.4 or later, from squashfs-tools, for an AppImage, which only a project that [opts in](fledge-kdl.md#opt-in-components) gets.
- `dpkg-shlibdeps`, from dpkg-dev, when `system-libraries` lists libraries a `.deb` depends on: see [`linux`](fledge-kdl.md#linux). fledge writes the `.deb` itself. An app for Linux with musl gets neither a `.deb` nor an `.rpm`.
- On Linux with glibc, the glibc of the runtime you build on, or a newer one, to compile a gem or write its commands, since the runtime's Ruby does both: for the default runtime on ARM64, 2.39, and for every other, 2.28.
- To build an app that runs on every Linux with glibc its runtime does, a Linux with that same glibc: AlmaLinux 10 for the default runtime on ARM64, and AlmaLinux 8 for every other.
- Alpine comes without what compiling a gem needs: a compiler, the C library's headers, and `make` (`gcc`, `musl-dev`, and `make`, or `build-base`, which brings them and `g++`).
- For an app for Linux with musl, a Linux with musl on the same processor, such as an Alpine container, and a C++ compiler's static `libstdc++.a`, which Alpine's `g++` package installs, to compile a gem with a C++ extension, or GCC's static `libgcc_eh.a`, which Alpine's `gcc` package installs, to compile one with a Rust extension: see [Ship gems with C extensions](../how-to/native-gems.md#linux-with-musl).

### Windows

- The Windows SDK's `signtool`, for `--sign`: `winget install Microsoft.WindowsSDK.10.0.26100`.
- MSYS2's toolchain, for a gem compiled from source, as RubyInstaller's installer with the devkit or its `ridk install` sets it up. [Windows without MSYS2](../how-to/native-gems.md#windows-without-msys2) says what you can build when you don't have it.
- Microsoft's [Visual C++ Redistributable for x64](https://aka.ms/vc14/vc_redist.x64.exe), on ARM64 Windows too, for a [windowed Mac app](#a-mac-app-built-on-linux-or-windows), since rcodesign, which seals it, needs the redistributable's `VCRUNTIME140.dll`, and Fledge ships none of Microsoft's files. A build that can't run rcodesign stops before it writes the app.

The runtime brings the rest: Fledge's launchers and NSIS, which writes a setup program for either Windows processor.

### iOS

A Mac with Apple silicon and Xcode 16 or later builds the app. Writing its project doesn't need a tool from Apple, so [any desktop](#desktops) can do it, unless:

- a gem has an extension that no Mac has [compiled yet](../how-to/compile-once-on-a-mac.md), which takes Xcode's compilers, and, for a Rust extension, Rust with the `aarch64-apple-ios` and `aarch64-apple-ios-sim` targets; or
- the app's host has a `project.yml`, which takes [XcodeGen](https://github.com/yonaskolb/XcodeGen) on `PATH`.

The project lists your app's symbolic links, and the build on the Mac makes them again. A link that your host holds stays a link in the project, and a copy that can't keep links loses it. Two files or folders of an app whose names differ only in case, or in the form of their Unicode, are refused, since a Mac's usual disk keeps one of them. A Windows computer keeps neither executable files nor, for most accounts, symbolic links, so for a project written there, fledge takes the links of your project, and of a git or path gem, from git, as for [another platform](#build-for-another-platform), and the files have no executable permissions. For a project in a git repository, that takes [Git](https://git-scm.com) on `PATH`.

### Android

The Android SDK, a JDK 17 or later, and the project's Gradle wrapper, which downloads Gradle 9.9.4. For a gem's extension, the Android NDK (Fledge's runtime is built with r30), on a Mac, x86-64 Linux, or x64 Windows. For a Rust extension, Rust with the `aarch64-linux-android` and `x86_64-linux-android` targets.

## What the computer that runs the app needs

Nothing of Ruby. The app needs only what its system has, plus:

- on Linux, the libraries listed in `fledge.kdl`'s `system-libraries` and `system-typelibs`, which the app checks for when it starts;
- on Linux, FUSE 3, with its `fusermount3`, to start the app from its AppImage, since the AppImage runtime at the front of that file mounts the app's file system with FUSE; the app's folder, unpacked from its `.tar.gz`, needs no FUSE;
- on Windows, Microsoft's Visual C++ Redistributable, when `visual-c-runtime` is `central`, which the app checks for when it starts, and the setup program installs.
