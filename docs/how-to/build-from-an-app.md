# Build an app from another app

`fledge build --from APP` builds a new app from one fledge already built: it keeps that app's runtime and gems, and takes a new project from the folder you give it. It resolves no gems, compiles none, and downloads no runtime. Use it when the new app's Ruby code differs from the old one's and its gems don't.

## Build from a built app

Say `dist/Engine-x86_64-linux` is an app fledge built, with a game engine's gems. A folder, `../rocket-run`, holds a new game: its `main.rb`, the rest of its Ruby files, and a `fledge.kdl`, with no `Gemfile`:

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

Build it from the engine:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge build --from dist/Engine-x86_64-linux ../rocket-run
```
<!-- SPDX-SnippetEnd -->

`--from` takes the app's folder, such as `dist/Engine-x86_64-linux`, or the folder inside it that holds its `app` folder, which on macOS is `Contents/Resources` in the `.app`. On macOS it takes the `.app` too. So a program in the app finds the app it runs in from its own path.

The new app has the engine's runtime, gems, `Gemfile`, and lockfile, the new project's files, and its own identity, icon, and installers. None of the engine's identity comes along. What the engine's gems need from the system, such as the libraries its `fledge.kdl` lists in `system-libraries`, comes along, so the new app checks for them at start, and a `.deb` or an `.rpm` depends on them.

## What the new project may hold

`--from` takes its gems from the old app, so the new project may not change them:

- no `Gemfile`, `gems.rb`, or gemspec;
- no file at a path the old app takes from its project, such as its `Gemfile.lock` or a gem it carries from a folder;
- no `program` nodes, and no `system-libraries`, `libraries`, `visual-c-runtime`, `ios`, or `android` in its `fledge.kdl`, since each changes the runtime or the gems;
- the same choice of runtime as the old app's project made, which [`accept-additional-license-obligations`](../reference/fledge-kdl.md#accept-additional-license-obligations) states: `accept-additional-license-obligations { opt-in-components }` for an app built on an opt-in runtime, and no such node for any other;
- no other release in [`ruby`](../reference/fledge-kdl.md#ruby) than the one the old app's ruby is from. A project that leaves the node out keeps that ruby. When it isn't the one your Fledge was tested with, the build says which release it is from.

The old app must have been built by this same version of Fledge, for this platform. fledge refuses one built by another version, or for another platform, and says so.

## From inside an app, on a computer with no Ruby

An app can build new apps from itself on a computer with no Ruby installed, such as a game engine that turns a person's game into an app of its own. Set [`build-tools`](../reference/fledge-kdl.md#build-tools) in the engine's `fledge.kdl`, and build the engine with the `fledge` app of a release:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
build-tools #true
```
<!-- SPDX-SnippetEnd -->

The engine then holds Fledge in its `tools/fledge` folder, and runs that `fledge` on the folder that holds its `app` folder, which is the folder above the one that holds `main.rb`. No gem of Fledge's goes in the engine's `Gemfile`. (A tool that developers install as a gem [gets Fledge another way](build-apps-from-your-own-tool.md).)

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
# main.rb, at the top of the engine's project. Run it as:
#   Engine /path/to/game /path/to/output
game, out = ARGV
abort "usage: Engine GAME OUTPUT" unless game && out

engine = File.dirname(__dir__)
program = Gem.win_platform? ? "fledge.exe" : "fledge"
fledge = File.join(engine, "tools", "fledge", program)
system(fledge, "build", "--from", engine, "--out", File.expand_path(out), File.expand_path(game), exception: true)
```
<!-- SPDX-SnippetEnd -->

`fledge` prints the path of each file it writes. Give `--out` a folder the person can write to, since the default is `dist` in the folder the engine was started from. The new app has Fledge only when the game's own `fledge.kdl` sets `build-tools` too.

Two systems need other tools that a computer may lack, which `build-tools` also puts in `tools`: Windows needs the runtime's launchers, and NSIS for a setup program, and Linux needs the AppImage runtime for an AppImage. Only an app built on the opt-in runtime holds NSIS or AppImage's runtime, so a Windows app that is to write setup programs, and a Linux app that is to write AppImages, choose `opt-in-components` in [`accept-additional-license-obligations`](../reference/fledge-kdl.md#opt-in-components) too. A Windows app built without `build-tools` can still be built from, when this computer has this Fledge's Windows runtime in its cache or in `FLEDGE_RUNTIME_DIR`.

A Windows app built on the default runtime leaves NSIS out of its `tools` folder, and the build says so. `fledge build --from` such an app refuses to write a setup program, and gives the line that would have put NSIS there: `accept-additional-license-obligations { opt-in-components }` in the `fledge.kdl` of the project that built the app. The new project may instead leave `nsis` out of its `installers`.

## On macOS

The new app gets a bundle of its own, with its `Info.plist` and signature. fledge copies the old app's launcher and signs the copy ad hoc before it uses it, so nothing of the old app's signature carries over. Sign the new app as any other, with `--sign`.
