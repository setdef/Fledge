# Build an app from another app

An app you ship can build other apps, on a computer with no Ruby: a game engine can turn a person's game into an app of its own. In this guide, you put Fledge in such an app, and have it run a person's project and build it. The new app gets the gems that your app has, compiled as they are there, and any others that the person adds.

The examples make `Engine`, a console app that builds the game in a folder. [Apps that build other apps](../explanation/apps-that-build-apps.md) explains why it's done this way. A tool that developers install as a gem [gets Fledge another way](build-apps-from-your-own-tool.md), and an app that runs other people's projects without building them doesn't need Fledge in it.

<a id="from-inside-an-app-on-a-computer-with-no-ruby"></a>

## Put Fledge in your app

Write the engine's `fledge.kdl`. [`build-tools`](../reference/fledge-kdl.md#build-tools) puts Fledge in the app, in its `tools/fledge` folder, and each `program` is one that a person can run:

[`examples/engine/fledge.kdl`](../../examples/engine/fledge.kdl)

Leave Fledge out of the engine's `Gemfile`. Build the engine with the `fledge` app of a release, on each system that people run it on.

If one of the engine's gems is on no gem server, put its `.gem` file in the engine's `vendor/cache`, and [have Bundler write its SHA-256](gem-sources.md#no-network-or-a-gem-no-server-has) in `Gemfile.lock`.

## Build a game from inside the engine

Copy this program, which is the engine's `main.rb`. It gives the game the engine's gems, has Bundler write the game's `Gemfile.lock`, and builds the game:

[`examples/engine/main.rb`](../../examples/engine/main.rb)

The game's folder needs a `main.rb` and a [`fledge.kdl`](../reference/fledge-kdl.md). The engine can write the `fledge.kdl` too:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
name "Rocket Run"
version "1.0.0"
kind windowed
identifier "com.example.RocketRun"
icon "art/icon"
```
<!-- SPDX-SnippetEnd -->

The game's `fledge.kdl` starts from nothing, so write in it what the engine's has for the engine's gems:

- [`system-libraries` and `system-typelibs`](../reference/fledge-kdl.md#linux), and what else the gems need of a system;
- [`accept-additional-license-obligations`](../reference/fledge-kdl.md#accept-additional-license-obligations). A macOS library or a Microsoft DLL that the game asks for there comes from the engine;
- [`ruby`](../reference/fledge-kdl.md#ruby) and [`macos { minimum-version }`](../reference/fledge-kdl.md#macos). With others than the engine's, the build compiles the gems again.

Then a person builds the game with the engine:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ Engine ~/rocket_run ~/builds
```
<!-- SPDX-SnippetEnd -->

The engine prints what it does, and then the path of each file that it wrote. The first build downloads the runtime of the game's platform, unless [the engine carries it](#build-with-no-network).

A gem that was compiled for the engine goes in the game as it is, so the person doesn't need a compiler for it, and the build says `Using game_core 1.0.0 from Engine, compiled earlier`. When something differs, such as the game's `ruby`, the build says what, and compiles the gem. [What a build takes from the app](../reference/fledge-kdl.md#what-a-build-takes-from-the-app) lists what has to be the same.

## Run a game while a person makes it

A game doesn't have to be built to run. This program starts it from its folder, on the engine's Ruby:

[`examples/engine/play.rb`](../../examples/engine/play.rb)

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ Play ~/rocket_run
```
<!-- SPDX-SnippetEnd -->

The game gets the engine's gems, as the engine loads them. This works before the first build, with no `Gemfile` and no network, and for an engine that is signed or not.

It doesn't get a gem that the person added to the game's `Gemfile`, and a `require` of one stops with a `LoadError`. Have the engine build such a game, and start the app that it built.

> [!WARNING]
> Don't have a person run the game with the engine's `fledge bundle exec`. It stops, since the engine's gems aren't installed where Bundler looks, and `fledge bundle install` can stop with `Bundler found mismatched checksums`: some of the engine's `.gem` files [aren't the published ones](../reference/built-app.md#the-gem-files-of-an-app-that-builds-others).

## Let a person add gems

A person adds a gem to the game's `Gemfile`, which the first build writes, as in any Ruby project:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
gem "rainbow"
```
<!-- SPDX-SnippetEnd -->

The next build asks RubyGems.org for it, writes `Gemfile.lock` again, and keeps the gem's file in the person's cache, in `~/.cache/fledge/gems`, so later builds don't download it. A gem with an extension needs [a compiler](native-gems.md#compile-from-source), unless it's published compiled for the person's computer.

The engine's gems stay at the engine's versions, since the program writes each one's version in the game's `Gemfile`. When a later version of your engine has other versions, have it write those lines again.

> [!WARNING]
> When RubyGems.org has a gem of the same name and version as one of the engine's, with other contents, Bundler stops with `Bundler found mismatched checksums` once a person adds a gem to a game that has a `Gemfile.lock`. Give a gem that you don't publish a name that no gem on RubyGems.org has.

## Build for another system

`fledge build --target` [builds for another platform](every-platform.md) from inside the engine too, when each of the engine's gems is Ruby alone, is locked as source, or has a build for that platform on RubyGems.org. Have the engine run its `fledge` twice in the game's folder, the first time with a network:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge bundle lock --add-platform x86_64-linux
$ fledge build --target x86_64-linux
```
<!-- SPDX-SnippetEnd -->

A gem with an extension [compiles for Windows and Linux](native-gems.md#compile-for-another-platform) this way, and not for macOS.

When a gem is on no server and the engine has only the `.gem` file built for its own platform, such as `game_core-1.0.0-arm64-darwin.gem`, Bundler can't lock the gem for another. Put the gem's source in the engine's `vendor/cache` in its place, as `game_core-1.0.0.gem`: `fledge build` compiles it for the engine once, and on a person's computer for each other system. Or have the person build the game with the engine's app for that system, on a computer that runs it.

## Build for iPhone and Android

A phone's app takes every gem as source, so a game can go on a phone only when the engine's gems are Ruby alone or locked as source. Write an `identifier` in the game's `fledge.kdl`, and have the engine run its `fledge` in the game's folder:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge bundle lock --add-platform ruby
$ fledge ios project
$ fledge android project
```
<!-- SPDX-SnippetEnd -->

Each project is then [built with Xcode or Gradle](phones.md), which the person installs on their computer. A gem with an extension also needs Xcode for the first, and the Android NDK for the second.

## Build with no network

Once `Gemfile.lock` is written, a build downloads only what [Build without reaching GitHub](runtimes.md) lists. Put those files in a folder of the engine's, `downloads`, and the engine's program copies what the person's cache lacks from there. To collect them, in the engine's project, on macOS or Linux, or in Git Bash on Windows:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ XDG_CACHE_HOME="$PWD/../engine-cache" fledge build
$ mkdir downloads
$ cp -R ../engine-cache/fledge/runtimes/v* ../engine-cache/fledge/runtimes/outfit downloads
$ cp ../engine-cache/fledge/runtimes/fledge-*.tar.gz downloads
$ fledge build
```
<!-- SPDX-SnippetEnd -->

The first build fills an empty cache with the files for this platform, and the last one puts `downloads` in the engine. For x86-64 Linux, they add 27 MB to it. If git ignores `downloads`, list it in the engine's [`ship-ignored`](../reference/fledge-kdl.md#ship-ignored). Collect the files again when you upgrade Fledge.

To carry another platform's too, build something for it with the same `XDG_CACHE_HOME` before you copy. Copy the cache's `tools` folder too when a gem compiles for that platform, or for a windowed Mac app built on Linux or Windows.

These still need a network: a gem that a person adds, a gem from git, and `fledge bundle lock --add-platform`. So with no network, a game can be built for another platform only when its `Gemfile.lock` has that platform already.

## Sign the engine

[Sign the engine](signing.md) as you sign any app. You change nothing in its programs: a signed Mac engine runs and builds games as an unsigned one does.

A game isn't signed by you. To have the engine sign it for the person, add `--sign` and the person's identity to the engine's `fledge build`.

<a id="what-the-script-runs"></a>

## Change the program

The engine's `main.rb` is yours to change. Keep these parts of it, each of which prevents a failure that is hard to find later. [The explanation](../explanation/apps-that-build-apps.md#why-the-program-locks-the-gems-as-it-does) has the reasons.

- **Copy the `.gem` files, and never point Bundler's `cache_path` setting at the engine's.** Bundler deletes each file there that the game doesn't use.
- **Copy only files that the engine runs on.** Bundler can lock another platform's file without its SHA-256, and `fledge build` then refuses the lockfile.
- **Give Bundler an empty `XDG_CACHE_HOME`, and set `BUNDLE_NO_BUILD_EXTENSION`.** Bundler then says that extensions were not built, and `fledge build` sees to them.
- **Write the SHA-256s of the engine's `Gemfile.lock` in the game's** after Bundler has run.

The program passes over a gem that the engine takes from git or from a folder, since it has no `.gem` file. Write its line in the game's `Gemfile`, as [Ship gems from private servers, git, and folders](gem-sources.md) says. For one from git, Bundler needs git and the repository.

## Move from `--from`

If your engine runs `fledge build --from`, which `fledge` refuses, change it to an ordinary build:

1. Run [the program](#build-a-game-from-inside-the-engine) where the engine ran `fledge build --from`.
2. Write in each game's `fledge.kdl` what `--from` took from the engine, which the same section lists.
3. [Carry the downloads](#build-with-no-network), so that a game still builds without a network.
