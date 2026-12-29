# Build an app from another app

An app you ship can build other apps, on a computer with no Ruby: a game engine can turn a person's game into an app of its own. In this guide, you put Fledge in such an app, and have it build a person's project with `fledge build`. The new app gets the gems that your app has, compiled as they are there, and any others that the person chooses.

The examples build `Engine`, a console app that builds the game in a folder. A tool that developers install as a gem [gets Fledge another way](build-apps-from-your-own-tool.md).

## Put Fledge in your app

Set [`build-tools`](../reference/fledge-kdl.md#build-tools) in the engine's `fledge.kdl`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
build-tools #true
```
<!-- SPDX-SnippetEnd -->

The engine then holds Fledge in its `tools/fledge` folder, with nothing of Fledge's in its `Gemfile`. Build it with the `fledge` app of a release, on each system that people run it on.

If one of the engine's gems is on no gem server, put its `.gem` file in the engine's `vendor/cache`, and have Bundler write `Gemfile.lock` from the files there:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ BUNDLE_NO_BUILD_EXTENSION=1 fledge bundle install --local --redownload
```
<!-- SPDX-SnippetEnd -->

In PowerShell, set the variable first, with `$env:BUNDLE_NO_BUILD_EXTENSION = 1`. Leave `--local` out when the engine has other gems from a server. `--redownload` has Bundler install again a gem that is in Fledge's cache already, since it doesn't write the SHA-256 of one that it finds there. [What the script runs](#what-the-script-runs) explains the rest.

## Build a game from inside the engine

This is the whole of the engine's program. It gives the game the engine's gems, has Bundler write the game's `Gemfile.lock`, and builds the game:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
# main.rb of the engine's project. Run the engine as:
#   Engine /path/to/game /path/to/output
require "fileutils"
require "tmpdir"

game, out = ARGV.map { |path| File.expand_path(path) }
abort "usage: Engine GAME OUTPUT" unless game && out

program = Gem.win_platform? ? "fledge.exe" : "fledge"
fledge = File.join(File.dirname(__dir__), "tools", "fledge", program)

# The gems that the engine runs on, each with its .gem file.
gems = Gem.loaded_specs.values.select { |gem| gem.name != "bundler" && File.file?(gem.cache_file) }
cache = File.join(game, "vendor", "cache")
FileUtils.mkdir_p(cache)
FileUtils.cp(gems.map(&:cache_file), cache)

# The game's Gemfile, which the game's developer can add gems to.
gemfile = File.join(game, "Gemfile")
pins = gems.map { |gem| "gem \"#{gem.name}\", \"#{gem.version}\"\n" }
engines = "source \"https://rubygems.org\"\n\n#{pins.sort.join}"
File.write(gemfile, engines) unless File.file?(gemfile)

# Bundler writes Gemfile.lock when it is missing or older than the Gemfile.
unless FileUtils.uptodate?(File.join(game, "Gemfile.lock"), [gemfile])
  options = (File.read(gemfile) == engines) ? ["--local"] : []
  Dir.mktmpdir do |empty|
    env = { "BUNDLE_NO_BUILD_EXTENSION" => "1", "XDG_CACHE_HOME" => empty }
    system(env, fledge, "bundle", "install", *options, chdir: game, exception: true)
  end
end

system(fledge, "build", "--out", out, game, exception: true)
```
<!-- SPDX-SnippetEnd -->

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

`fledge` prints the path of each file it writes. The first build downloads the runtime of the game's platform, unless [the engine carries it](#build-with-no-network).

The game's `fledge.kdl` starts from nothing, so write in it what the engine's own has for the engine's gems, such as [`system-libraries`](../reference/fledge-kdl.md#linux), and the same [`accept-additional-license-obligations`](../reference/fledge-kdl.md#accept-additional-license-obligations) and [`ruby`](../reference/fledge-kdl.md#ruby). A macOS library or a Microsoft DLL that the game asks for there comes from the engine.

### What the script runs

`fledge bundle` is [Bundler, on the app's Ruby](gem-sources.md#run-bundler-with-fledge). It finds the engine's gems in the game's `vendor/cache`, and writes the SHA-256 of each into `Gemfile.lock`, which `fledge build` checks.

- **`--local`** keeps Bundler from asking a server. The script leaves it out once a person has changed the `Gemfile`.
- **`XDG_CACHE_HOME`** gives Bundler an empty folder to install in. Bundler writes the SHA-256 only of a gem that it installs, and in the person's cache it could find the gem installed already, or another build of it.
- **`BUNDLE_NO_BUILD_EXTENSION`** has Bundler compile nothing. Bundler says that a gem's extensions were not built, which is no fault: `fledge build` sees to them.

Bundler deletes from the game's `vendor/cache` each `.gem` file that the game doesn't use, so the script gives it copies. Never point Bundler's `cache_path` setting at the engine's own files, or Bundler deletes those.

The script copies only `.gem` files that the engine runs on, so each is for this computer's platform or for every platform. Don't add another platform's: Bundler can lock that one without its SHA-256, and `fledge build` then refuses the lockfile. A gem that the engine takes from git or from a folder has no `.gem` file, so the script passes over it: write its line in the game's `Gemfile` as [Ship gems from private servers, git, and folders](gem-sources.md) says. For one from git, Bundler needs git and the repository.

## Gems with an extension

A gem that was compiled for the engine goes in the game as it is, so the person needs no compiler for it. The build says so:

```
Using game_core 1.0.0 from Engine, compiled earlier
```

When something differs, such as the game's `ruby` or the gem's version, the build says what, and compiles the gem. [What a build takes from the app](../reference/fledge-kdl.md#what-a-build-takes-from-the-app) lists what has to be the same. A gem with an extension that the person adds needs [a compiler](native-gems.md#compile-from-source), unless it's published compiled for their computer.

## Let a person add gems

A person adds a gem to the game's `Gemfile`, as in any Ruby project:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
gem "rainbow"
```
<!-- SPDX-SnippetEnd -->

The next build asks RubyGems.org for it, writes `Gemfile.lock` again, and keeps the gem's file in the game's `vendor/cache`, so later builds don't download it. The engine's gems stay at the engine's versions, since the script writes each one's version in the `Gemfile`. When a new version of the engine has other versions, write those lines again.

> [!WARNING]
> When RubyGems.org has a gem of the same name and version as one of the engine's, with other contents, Bundler stops with `Bundler found mismatched checksums` as soon as a person adds a gem. Give a gem that you don't publish a name that no gem on RubyGems.org has.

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

Once `Gemfile.lock` is written, a build downloads only what [Build without reaching GitHub](runtimes.md) lists. The engine can carry those files and put them in the person's cache. To collect them, in the engine's project, on macOS or Linux, or in Git Bash on Windows:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ XDG_CACHE_HOME="$PWD/../engine-cache" fledge build
$ mkdir downloads
$ cp -R ../engine-cache/fledge/runtimes/v* ../engine-cache/fledge/runtimes/outfit downloads
$ cp ../engine-cache/fledge/runtimes/fledge-kit-*.tar.gz downloads
$ fledge build
```
<!-- SPDX-SnippetEnd -->

The first build fills an empty cache with the files for this platform, and the last one puts `downloads` in the engine. To carry another platform's too, build something for it with the same `XDG_CACHE_HOME` before you copy, and copy the cache's `tools` folder when a gem compiles for it. If git ignores `downloads`, list it in the engine's [`ship-ignored`](../reference/fledge-kdl.md#ship-ignored). Collect the files again when you upgrade Fledge.

Then have the engine copy what the person's cache lacks, before it runs `fledge build`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
downloads = File.join(__dir__, "downloads")
base = ENV["XDG_CACHE_HOME"].to_s
base = File.join(Dir.home, ".cache") if base.empty?
Dir.glob("**/*", base: downloads).each do |path|
  file = File.join(downloads, path)
  kept = File.join(base, "fledge", "runtimes", path)
  next if File.directory?(file) || File.file?(kept)

  FileUtils.mkdir_p(File.dirname(kept))
  FileUtils.cp(file, kept)
end
```
<!-- SPDX-SnippetEnd -->

`fledge` still checks the SHA-256 of each file. For x86-64 Linux, they add 27 MB to the engine.

These still need a network: a gem that a person adds, a gem from git, and `fledge bundle lock --add-platform`. So with no network, a game can be built for another platform only when its `Gemfile.lock` has that platform already.

<a id="from-inside-an-app-on-a-computer-with-no-ruby"></a>

## Build with --from

`fledge build --from APP` builds the new app from the files of one that is already built. It keeps that app's runtime and compiled gems, takes the project from the folder you give it, and works without a network or a compiler. It can't build for another platform or a phone, and the person can't add a gem.

In the engine's program, one line takes the place of everything after the line that sets `fledge`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
system(fledge, "build", "--from", File.dirname(__dir__), "--out", out, game, exception: true)
```
<!-- SPDX-SnippetEnd -->

`--from` takes the folder that holds the old app's `app` folder, which on macOS is `Contents/Resources` in a windowed app's `.app`, or the `.app` itself. It refuses an app that another version of Fledge built, or one for another platform. What the engine's gems need from the system, such as the libraries that its `fledge.kdl` lists in `system-libraries`, comes along. Nothing of the engine's identity does.

The project may not change the gems or the runtime, so it can't have:

- a `Gemfile`, `gems.rb`, or gemspec;
- a file at a path that the old app takes from its project, such as its `Gemfile.lock` or a gem it carries from a folder;
- `program` nodes, or `system-libraries`, `libraries`, `visual-c-runtime`, `ios`, or `android`, in its `fledge.kdl`;
- another choice of [runtime](../reference/fledge-kdl.md#opt-in-components) than the old app's project made, or another release in [`ruby`](../reference/fledge-kdl.md#ruby). A project with no `ruby` node keeps the old app's ruby, and the build says which release it is from when it isn't the one your Fledge was tested with.

`--from` writes a setup program or an AppImage only from an app built with [`opt-in-components`](../reference/fledge-kdl.md#opt-in-components), since only such an app has NSIS or AppImage's runtime in its `tools` folder. From any other Windows app, build a windowed game with `nsis` left out of its `installers`. A Windows app built without `build-tools` can be built from only when this Fledge's Windows runtime is in the cache or in `FLEDGE_RUNTIME_DIR`.

On macOS, the new app is signed ad hoc. To sign it as any other, give `--from` a `--sign` too.

### Change from --from to an ordinary build

1. Use [the script](#build-a-game-from-inside-the-engine) in place of the line with `--from`.
2. Write in each game's `fledge.kdl` what `--from` took from the engine: `system-libraries` and the rest of what its gems need of a system, `accept-additional-license-obligations`, and `ruby`.
3. [Carry the downloads](#build-with-no-network), so that a game still builds without a network.
