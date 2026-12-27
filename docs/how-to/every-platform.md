# Build your app for every platform

In this guide, you build one project's app for each platform that people run it on. `fledge build` builds for the computer it runs on, and `fledge build --target` for another platform, so you need fewer computers than you have platforms, and often only one.

The examples build `alibi`, a console app, for macOS, Linux on x86-64, and Windows on x64. [Desktops](../reference/platforms.md#desktops) lists every platform by the name that `--target` takes. For a phone's app, see [Build for iPhone and Android](phones.md).

## Choose the computers

Take a computer that can build all of what your app has:

| What your app has | The computers that build it |
| - | - |
| gems in Ruby alone, or with a build that `Gemfile.lock` locks for the platform | any |
| a gem to compile for Windows or Linux | a Mac, Windows, or Linux with glibc 2.34 or later ([Compile for another platform](native-gems.md#compile-for-another-platform)) |
| a gem to compile for macOS | a Mac, or any, once a Mac has [compiled the gem and you keep the result](compile-once-on-a-mac.md) |
| [`packages`](packages.md) for a macOS or Linux app | a Mac, or Linux |
| a disk image, or a signature with your Developer ID | a Mac |

[What each installer and signature takes](../reference/platforms.md#what-each-installer-and-signature-takes) has the rest of the installers and signatures. A few choices in `fledge.kdl`, such as `build-tools`, need a computer of the app's platform: see [What stops a build for another platform](../reference/platforms.md#what-stops-a-build-for-another-platform).

- **If you have a Mac,** build every platform's app on it.
- **If you have no Mac, or Macs are scarce,** as they can be on a CI service, build on Linux. Only a gem that has to be compiled for macOS takes a Mac, and only once, until the gem or the app's Ruby changes.

## Lock the gems for each platform

A project with no `Gemfile` skips this step. Otherwise, `Gemfile.lock` has to list `ruby`, which stands for every gem's source, or each platform, under `PLATFORMS`. Add the platforms, so that a gem that publishes a compiled build for one ships that build:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge bundle lock --add-platform arm64-darwin x86_64-linux x64-mingw-ucrt
```
<!-- SPDX-SnippetEnd -->

> [!WARNING]
> **A condition in the `Gemfile` asks about the computer that builds, not about the app's platform.** A Windows app that you build on a Mac then lacks the gem, and no message says so. Write `platforms:`, which fledge judges by the app's platform:
>
> <!-- SPDX-SnippetBegin -->
> <!--
>   SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
>   SPDX-License-Identifier: MIT-0
> -->
> ```ruby
> # Wrong: false on a Mac, whichever platform the app is for.
> gem "wmi-lite" if Gem.win_platform?
> # Right: in the Windows app, and in no other.
> gem "wmi-lite", platforms: :windows
> ```
> <!-- SPDX-SnippetEnd -->

## Build each app

Run a build for each platform. On a Mac:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge build
$ fledge build --target x86_64-linux
$ fledge build --target x64-mingw-ucrt
```
<!-- SPDX-SnippetEnd -->

Each build writes what `fledge.kdl` asks for on that platform: the app's folder, its archive, its installers, and its packages. The files of one platform don't replace another's, so every build can write into the same `dist`. The first build for a platform downloads its runtime, and the first that compiles a gem for another platform also downloads a compiler.

A build that your computer can't make stops before it compiles anything, and lists each reason, with what to do instead.

## Build on a CI service

This GitHub Actions workflow builds the three apps in one Linux job, on every push:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```yaml
name: Apps
on: push
permissions:
  contents: read
jobs:
  apps:
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v7
      - uses: jdx/mise-action@v5
      - run: fledge build
      - run: fledge build --target arm64-darwin
      - run: fledge build --target x64-mingw-ucrt
      - uses: actions/upload-artifact@v7
        with:
          name: apps
          path: |
            dist/*.gem
            dist/*.sha256
            dist/*.tar.gz
            dist/*.tgz
            dist/*.whl
            dist/*.zip
          if-no-files-found: error
```
<!-- SPDX-SnippetEnd -->

`mise-action` installs the `fledge` that the project's `mise.toml` lists ([Install it with mise](install-fledge.md#install-it-with-mise)). For an app with a gem to compile for macOS, commit the files that a Mac compiled, or have a job on a Mac write them, as [Compile on a CI service's Mac](compile-once-on-a-mac.md#compile-on-a-ci-services-mac) does.

> [!WARNING]
> A gem that a Linux computer compiles for its own platform can need that computer's glibc, and the app then doesn't start on an older Linux. The build warns you. [Linux: the glibc an app needs](native-gems.md#linux-the-glibc-an-app-needs) says how to keep the app running there.

## Try each app on its own system

fledge checks that each compiled file can load on the app's platform, but it can't run a Windows app on a Mac. Before you hand an app out, run it through what it does on a computer of its platform, with the oldest version of the system that you support. A CI service's runner does too, and so does a container for Linux.

Look hardest at a gem that was compiled on another computer: it can [do something other than one compiled on its own platform](native-gems.md#how-such-a-gem-differs). Try a Mac app that you built on Linux or Windows as a download, since [macOS stops one that isn't signed with a Developer ID](../reference/platforms.md#a-mac-app-built-on-linux-or-windows). [How an app built elsewhere differs](../reference/platforms.md#how-an-app-built-elsewhere-differs) lists everything else.

## Hand the apps out

- [Include the notices of your app's gems](gem-notices.md), before the first release.
- [Publish your app to package registries](packages.md), such as RubyGems.org, npm, and PyPI.
- [Publish your app through Homebrew, Scoop, WinGet, or mise](package-managers.md), from the archives.
- [Sign and notarize an app](signing.md), so that macOS and Windows open it without a warning.
