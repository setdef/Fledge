# Build without reaching GitHub

Each app carries a Fledge runtime, a Ruby built to run from any folder. `fledge build` puts it together from two files: the kit, which holds what Fledge adds to Ruby, and an archive of the ruby that [Outfit](https://github.com/outfit-rb/builds) builds. It downloads the kit from Fledge's GitHub release and the archive from Outfit's, checks the SHA-256 of each, and keeps them in its cache. This guide covers building on a computer that can't, or shouldn't, reach GitHub.

## Where fledge looks

fledge takes both files from the first of these that applies:

1. **`FLEDGE_RUNTIME_DIR`**, when it is set: a folder that holds both. fledge looks there and nowhere else.
2. **The cache**, `$XDG_CACHE_HOME/fledge/runtimes`, or `~/.cache/fledge/runtimes` when `XDG_CACHE_HOME` is not set.
3. **`FLEDGE_RUNTIME_MIRROR`**, when it is set: a server that holds copies of both, which fledge downloads from into the cache.
4. **The two releases** on GitHub, `setdef/Fledge` for the kit and `outfit-rb/builds` for the archive, downloaded into the cache.

A kit must have the SHA-256 that Fledge's release lists for it in `SHA256SUMS`, and the archive the SHA-256 that the kit gives, so fledge uses only a pair that Fledge's CI built and tested together, unless [your project chose another ruby](#a-ruby-your-project-chose). A file in the cache that doesn't match is downloaded again, and one from a mirror or a folder fails the build.

fledge reads `SHA256SUMS` from GitHub the first time, whether the files come from a folder, a mirror, or the releases, and keeps it in its cache. A computer that never reaches GitHub needs that file in its cache's `fledge/runtimes` folder, as `vVERSION/SHA256SUMS`, or a kit [used unchecked](#a-runtime-you-built-yourself).

## Fill the cache ahead of time

On a computer that can reach GitHub, one build fills the cache for its platform. Copy `~/.cache/fledge/runtimes` to the same place on the offline computer, and its builds find the files there. A kit's name has the version and platform, such as `fledge-kit-0.33.0-x86_64-linux.tar.gz`, and Outfit's archives are kept apart by SHA-256, so files for several versions and platforms can share a cache. A platform's [opt-in runtime](../reference/fledge-kdl.md#opt-in-components) has a kit of its own, whose name has `-optin` after the platform, such as `fledge-kit-0.33.0-x86_64-linux-optin.tar.gz`, and takes another archive. Only a project that sets `opt-in-components` in `accept-additional-license-obligations` uses it, so for such a project, fill the cache with a build of it, and put both of its files in the folder or on the mirror.

## Keep the files in a folder

To keep the files with a project, or on a shared drive, download the kit from [Fledge's release](https://github.com/setdef/Fledge/releases/tag/v0.37.12) and the archive from Outfit's into one folder, each under the name its release gives it, and point fledge at it:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ export FLEDGE_RUNTIME_DIR=/srv/fledge-runtimes
$ fledge build
```
<!-- SPDX-SnippetEnd -->

The `fledge-kit.json` in a kit gives the URL and SHA-256 of the archive it takes. To print it, run:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ tar -xzOf fledge-kit-0.33.0-x86_64-linux.tar.gz fledge-runtime-x86_64-linux/fledge-kit.json
```
<!-- SPDX-SnippetEnd -->

Keep a folder for each version of Fledge. Outfit publishes the archive of one Ruby under the same name in each of its releases, so two versions of Fledge can need different files of that name. A folder that lacks a file, or holds another archive than the kit's, fails the build, naming the file it needs.

## A ruby your project chose

A project that chooses a release of Outfit's with [`ruby`](../reference/fledge-kdl.md#ruby) takes that release's archive in place of the one in the kit, from the same places in the same order. Outfit's releases use the same file names, so a folder and a mirror have a chosen archive in a folder of its release, such as:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```
/srv/fledge-runtimes/outfit-rb/builds/v1.0.2/ruby-4.1.0.x86_64_linux.tar.gz
https://artifacts.example.com/fledge/outfit-rb/builds/v1.0.2/ruby-4.1.0.x86_64_linux.tar.gz
```
<!-- SPDX-SnippetEnd -->

Beside it, the build needs the kit where it always is. When a folder lacks the archive, the build fails and names the path to put it at and the address to copy it from.

fledge checks the archive against the `SHA256SUMS` of its release, which it reads from GitHub the first time, never from a folder or a mirror, and keeps in its cache. A computer that never reaches GitHub needs that file in its cache's `fledge/runtimes` folder, as `outfit-rb/builds/v1.0.2/SHA256SUMS`. `FLEDGE_RUNTIME_DIR_UNCHECKED` changes nothing here: fledge always checks an archive of Outfit's.

To ready an offline computer, build the project once on an online one with the same system and processor, and copy the cache.

## Mirror the releases

A company that proxies downloads can serve the files from its own server. fledge downloads both from `MIRROR/v0.37.12/NAME`, so lay the files out by Fledge's release tag:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ export FLEDGE_RUNTIME_MIRROR=https://artifacts.example.com/fledge
$ fledge build
Downloading fledge-kit-0.33.0-x86_64-linux.tar.gz from https://artifacts.example.com/fledge/v0.33.0
...
```
<!-- SPDX-SnippetEnd -->

A mirror that lacks a file, or serves other bytes, fails the build. fledge never falls back to GitHub for either file when a mirror is set, so a build that passes got both from the mirror.

## rcodesign, for a Mac app

To seal a windowed Mac app [built on Linux or Windows](../reference/platforms.md#a-mac-app-built-on-linux-or-windows), fledge runs rcodesign, which it takes from the same places as a runtime's files, and checks against the SHA-256 it pins:

- **In `FLEDGE_RUNTIME_DIR`,** when that is set, under the name its release gives it. A build that lacks it there names the file and the address to copy it from.
- **In the cache,** in `fledge/runtimes/tools`. To fill it for an offline computer, build a windowed Mac app once on an online computer with the same system and processor, and copy the cache.
- **On `FLEDGE_RUNTIME_MIRROR`,** as `MIRROR/vVERSION/NAME`, beside the runtime's files.

A build that makes no windowed Mac app, or runs on a Mac, never looks for it.

<a id="llvm-mingw-for-gems-compiled-for-windows"></a>

## llvm-mingw, for gems compiled for another platform

To [compile a gem for another platform](native-gems.md#compile-for-another-platform), fledge takes llvm-mingw, and for a Linux app the system's files too, from the same places as a runtime's files, and checks each against the SHA-256 it pins:

- **In `FLEDGE_RUNTIME_DIR`,** when that is set, under the name its release gives it. When the folder lacks one, fledge says the file's name and the address to copy it from.
- **In the cache,** in `fledge/runtimes/tools`, where fledge also unpacks them. To fill it for an offline computer, build an app for the platform once on an online computer with the same system and processor, and copy the cache.
- **On `FLEDGE_RUNTIME_MIRROR`,** as `MIRROR/vVERSION/NAME`, beside the runtime's files.

Such a build also needs the runtime's files for the computer it runs on, whose Ruby compiles the gem, beside those for the app's platform.

A build that compiles nothing for another platform never looks for them.

## makensis, for a Windows app

To write the setup program of a windowed Windows app [built on macOS or Linux](../reference/platforms.md#a-windows-app-built-on-macos-or-linux), fledge runs a build of NSIS's compiler, `makensis`, that Fledge's release publishes. It takes the file from the same places as a kit, and checks it against `SHA256SUMS` as it does a kit. The file's name has Fledge's version and the computer that builds:

| Computer that builds | File |
| - | - |
| Mac with Apple silicon | `fledge-makensis-VERSION-arm64-darwin.tar.gz` |
| Linux on x86-64, with glibc or musl | `fledge-makensis-VERSION-x86_64-linux-musl.tar.gz` |
| Linux on ARM64, with glibc or musl | `fledge-makensis-VERSION-aarch64-linux-musl.tar.gz` |

Put it in the folder that `FLEDGE_RUNTIME_DIR` gives, or on the mirror, beside the Windows kit and the archive of Outfit's that the kit takes. To fill the cache of an offline computer, build a windowed Windows app once on an online computer with the same system and processor, and copy the cache.

A build on Windows never looks for it, and neither does one whose app gets no setup program.

## A runtime you built yourself

A kit built from Fledge's source has a SHA-256 no release lists. `bundle exec rake runtime` writes it to `tmp/runtime`, with the archive of Outfit's it takes. Point `FLEDGE_RUNTIME_DIR` there, and tell fledge to use the kit unchecked:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ export FLEDGE_RUNTIME_DIR=~/src/fledge/tmp/runtime
$ export FLEDGE_RUNTIME_DIR_UNCHECKED=1
```
<!-- SPDX-SnippetEnd -->

On a Mac, that task also writes [makensis](#makensis-for-a-windows-app) for the Mac there. On Linux, the build of a musl runtime writes the one for that processor.

fledge says on standard error, each time, that it used a kit unchecked. It still checks Outfit's archive against the kit. A Fledge whose version has no release downloads no kit, and builds only from a folder.

<a id="when-the-release-no-longer-has-the-runtime"></a>

## When a release no longer has a file

A release, of Fledge's or of Outfit's, may have to be withdrawn, or a file in it. When GitHub answers 404, 410, or 451 (the status for a file withheld for legal reasons) for a file your Fledge needs, the build fails and tells you to [upgrade](install-fledge.md#upgrade-or-remove-it):

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge build
fledge build: could not download https://github.com/setdef/Fledge/releases/download/v0.33.0/fledge-kit-0.33.0-x86_64-linux.tar.gz: 404 Not Found. Fledge 0.33.0's fledge-kit-0.33.0-x86_64-linux.tar.gz is no longer available there. Upgrade Fledge: its releases are listed at https://github.com/setdef/Fledge/releases. To build on runtimes you built yourself (rake runtime), set FLEDGE_RUNTIME_DIR to a folder of them and FLEDGE_RUNTIME_DIR_UNCHECKED=1.
```
<!-- SPDX-SnippetEnd -->

The message says nothing of why the file is gone. A computer that has both files in its cache keeps building with them. No network, a timeout, a server's error, and a mirror that lacks a file don't say the file is gone, so none of them tells you to upgrade.

## Gems

The kit and the archive are two downloads; the gems are others. fledge takes each gem's `.gem` file from the project's `vendor/cache`, from RubyGems' caches, or from its own cache before it downloads it, so `fledge bundle cache --all-platforms` on a connected computer readies a project for an offline one. See [Ship gems from private servers, git, and folders](gem-sources.md).

## Downloads that stall

fledge gives up on a download that moves less than 10,000 bytes a second for 30 seconds, and reports a long download's progress on standard error every 15 seconds. It tries a download that fails for a moment (a dropped connection, a stall, or a server's 408, 429, or 5xx answer) three more times, after 2, 4, and 8 seconds, and never tries again one the server refused. Two builds that need the same file at once download it once: the second waits for the first.
