# Compile a Mac or iOS app's gems once

Only a Mac compiles a gem's extension for macOS, iPhone, or iPad. In this guide, you compile an app's gems on a Mac once, keep the results in the project, and then build the Mac app, or write the iOS app's Xcode project, on Linux or Windows as often as you like. A CI service's Mac does as well as one of yours.

An app whose gems are Ruby alone, or publish a build that `Gemfile.lock` locks for `arm64-darwin`, needs none of this for macOS. A phone takes every gem's source build, so for iOS each gem with an extension needs it.

## Compile the gems

On a Mac with [what compiling a gem needs](native-gems.md#compile-from-source), run the command for each app you ship, in the project:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge vendor
/Users/you/basket/vendor/fledge/arm64-darwin/sqlite3-2.10.2.tar.gz
$ fledge ios vendor
/Users/you/basket/vendor/fledge/ios/sqlite3-2.10.2.tar.gz
```
<!-- SPDX-SnippetEnd -->

`fledge vendor` is for the Mac app, and `fledge ios vendor` for the iPhone and iPad app, for devices and the Simulator both; it needs Xcode, as [Build for iPhone and Android](phones.md) does. The `sqlite3` gem of this example also needs `pkg-config`, as it does for a Mac app ([A gem that builds a C library](phones.md#a-gem-that-builds-a-c-library)). Each writes a file for each gem into `vendor/fledge`, and prints the files' paths. When no gem has to be compiled, the command says so and writes nothing.

Commit `vendor/fledge`, or copy it into the project on the other computer. When git ignores the folder, the command warns you, since a commit would leave the files out.

> [!WARNING]
> A file in `vendor/fledge` is code that runs in your app, on the computer of everyone who opens it. fledge can tell that a file is damaged or is for another gem, but not that someone put other code in it. Take such a file only from someone you trust, and in a project that takes changes from strangers, have your CI service's Mac write the files.

## Build on Linux or Windows

Build as you would for any other platform. No flag is needed:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge build --target arm64-darwin
Using sqlite3 2.10.2 from vendor/fledge/arm64-darwin, compiled earlier
/home/you/basket/dist/Basket-arm64-darwin.tar.gz
$ fledge ios project
Using sqlite3 2.10.2 from vendor/fledge/ios, compiled earlier
/home/you/basket/dist/Basket-ios
fledge ios project: To build the app, copy /home/you/basket/dist/Basket-ios to a Mac, and open Basket.xcodeproj there in Xcode.
```
<!-- SPDX-SnippetEnd -->

The app holds the files it holds when a Mac compiles its gems and builds it, less [what differs between computers](../reference/platforms.md#build-for-another-platform). A build on a Mac uses the files too, so it compiles nothing either. `vendor/fledge` stays out of the app.

## Compile again when something changed

fledge uses a file only for what it was compiled from and for. Compile again on a Mac when one of these changes:

- the gem's version, or for a gem from git, the commit that `Gemfile.lock` locks;
- for a gem from a folder, any file there that git doesn't ignore;
- the gem's build options in Bundler's settings (`build.NAME`), which have to be the same on the Mac and where you build;
- a gem that it depends on, since its build may use that gem's files;
- the Ruby that Fledge's runtime holds, which a newer version of Fledge can change, and which [`opt-in-components`](../reference/fledge-kdl.md#opt-in-components) changes.

On Linux and Windows, a build then stops before it compiles anything, and names each gem, its file, and what changed. On a Mac, a build says so, and compiles the gem itself.

Run the same command again. It compiles only what changed, and leaves every other file as it was, byte for byte, so a commit shows only what changed. It also names the files that no gem of the app uses any longer. To delete them, add `--prune`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge vendor --prune
```
<!-- SPDX-SnippetEnd -->

When the project is itself a gem with an extension, every change to a file of the project is a change to the gem. Keep the extension in a gem of its own, in a folder of the project, so that only a change there needs the Mac.

## Compile on a CI service's Mac

This GitHub Actions workflow compiles both apps' gems on a Mac, hands `vendor/fledge` to a Linux job as an artifact, and builds the Mac app and writes the Xcode project there:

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
  gems:
    runs-on: macos-26
    steps:
      - uses: actions/checkout@v7
      - uses: jdx/mise-action@v5
      - run: fledge vendor
      - run: fledge ios vendor
      - uses: actions/upload-artifact@v7
        with:
          name: compiled-gems
          path: vendor/fledge
          if-no-files-found: error
  apps:
    needs: gems
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v7
      - uses: jdx/mise-action@v5
      - uses: actions/download-artifact@v8
        with:
          name: compiled-gems
          path: vendor/fledge
      - run: fledge build --target arm64-darwin
      - run: fledge ios project
```
<!-- SPDX-SnippetEnd -->

`mise-action` installs the `fledge` that the project's `mise.toml` lists ([Install it with mise](install-fledge.md#install-it-with-mise)), so both jobs run one version. When you commit `vendor/fledge` too, the Mac job compiles only what changed since.

## What it doesn't do

- **Compile for Windows, Linux, or Android.** Build those apps on [a computer that compiles for them](native-gems.md#compile-for-another-platform).
- **Compile for an app that ships macOS libraries of yours.** An app whose `fledge.kdl` lists `libraries` in [`accept-additional-license-obligations`](../reference/fledge-kdl.md#accept-additional-license-obligations) is built only on a Mac, where those libraries are, so `fledge vendor` refuses it, and a build there compiles every gem.
- **Tell you anything of the Mac.** The files hold neither your user's name nor a folder of the Mac's: fledge takes out [what a compiler records](../reference/differences.md#what-a-gems-build-writes-for-itself). A gem's build that writes such a thing itself, such as the computer's name, still does.
