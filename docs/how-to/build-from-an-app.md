# Build an app from another app

An app you ship can build other apps, on a computer with no Ruby: a game engine can turn a person's game into an app of its own. In this guide, you put Fledge in such an app, and have it build a person's project with `fledge build`. The new app gets the gems that your app has, compiled as they are there, and any others that the person chooses.

The examples build `Engine`, a console app that builds the game in a folder. A tool that developers install as a gem [gets Fledge another way](build-apps-from-your-own-tool.md).

<a id="from-inside-an-app-on-a-computer-with-no-ruby"></a>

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

In PowerShell, set the variable first, with `$env:BUNDLE_NO_BUILD_EXTENSION = 1`. Leave `--local` out when the engine has other gems from a server, or a gem that depends on one that Ruby carries, as `irb` depends on `erb`. `--redownload` has Bundler install again a gem that is in Fledge's cache already, since it doesn't write the SHA-256 of one that it finds there. [What the script runs](#what-the-script-runs) explains the rest.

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

# The SHA-256 of each of the engine's gems, as the engine's project has it.
sums = File.read(File.join(__dir__, "Gemfile.lock")).scan(/^  (\S+ \(\S+\)) (sha256=\h+)$/)
# A lockfile's text with those on their gems' lines, or with none, given names.
with_sums = lambda do |text, entries = sums|
  entries.reduce(text) { |done, (gem, sum)| done.sub(/^  #{Regexp.escape(gem)}( sha256=\h+)?$/) { "  #{gem} #{sum}".rstrip } }
end

# Bundler writes Gemfile.lock when it is missing, is older than the Gemfile, or
# lacks one of those SHA-256s, as after a run that stopped.
lockfile = File.join(game, "Gemfile.lock")
lock = File.file?(lockfile) ? File.read(lockfile) : ""
unless FileUtils.uptodate?(lockfile, [gemfile]) && lock == with_sums.(lock)
  alone = File.read(gemfile) == engines
  # Bundler stops at a signed .gem file when Gemfile.lock has the published SHA-256.
  without = with_sums.(lock, sums.map(&:first))
  File.write(lockfile, without) if alone && without != lock
  Dir.mktmpdir do |empty|
    env = { "BUNDLE_NO_BUILD_EXTENSION" => "1", "XDG_CACHE_HOME" => empty }
    system(env, fledge, "bundle", *(alone ? %w[install --local --no-cache] : %w[lock]), chdir: game, exception: true)
  end
  File.write(lockfile, with_sums.(File.read(lockfile)))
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

The game's `fledge.kdl` starts from nothing, so write in it what the engine's own has for the engine's gems, such as [`system-libraries` and `system-typelibs`](../reference/fledge-kdl.md#linux), and the same [`accept-additional-license-obligations`](../reference/fledge-kdl.md#accept-additional-license-obligations), [`ruby`](../reference/fledge-kdl.md#ruby), and [`macos { minimum-version }`](../reference/fledge-kdl.md#macos). With another `minimum-version`, a build for macOS compiles each gem again. A macOS library or a Microsoft DLL that the game asks for there comes from the engine.

### What the script runs

`fledge bundle` is [Bundler, on the app's Ruby](gem-sources.md#run-bundler-with-fledge). It finds the engine's gems in the game's `vendor/cache`, and writes the game's `Gemfile.lock`, whose SHA-256 of each gem `fledge build` checks.

- **`install --local --no-cache`** locks the engine's gems alone, and doesn't ask a server. With `--no-cache`, Bundler leaves `vendor/cache` as it is. Without it, Bundler looks for the `.gem` file of each gem to put there, and stops at one that Ruby carries, such as `erb`, which `irb` depends on.
- **`lock`** locks the gems that a person added too, with the SHA-256 that RubyGems.org gives for each. It doesn't install gems or hash their files, so the SHA-256 of a gem that no server has stays empty.
- **The engine's SHA-256s** then replace what Bundler wrote for the engine's gems. In a signed Mac app, a gem that came compiled has [another SHA-256 than the one its author published](signing.md#the-gem-files-in-a-signed-mac-app). The published one is in the engine's `Gemfile.lock`, so the game's `Gemfile.lock` agrees with RubyGems.org, and stays right when you sign the next version of the engine. `fledge build` takes such a gem from the engine, and says so. Before `install`, the script takes the engine's SHA-256s out of the game's `Gemfile.lock`, since Bundler would stop at the signed file. The rest of the file stays, such as a platform that a person added.
- **`XDG_CACHE_HOME`** gives Bundler an empty folder to install in. Bundler writes the SHA-256 only of a gem that it installs, and in the person's cache it could find the gem installed already, or another build of it.
- **`BUNDLE_NO_BUILD_EXTENSION`** has Bundler compile nothing. Bundler says that a gem's extensions were not built, which is no fault: `fledge build` sees to them.

The script gives Bundler copies of the engine's `.gem` files. Never point Bundler's `cache_path` setting at the engine's files instead: `fledge bundle install` without `--no-cache` deletes from that folder each `.gem` file that the game doesn't use.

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

The next build asks RubyGems.org for it, writes `Gemfile.lock` again, and keeps the gem's file in the person's cache, in `~/.cache/fledge/gems`, so later builds don't download it. The engine's gems stay at the engine's versions, since the script writes each one's version in the `Gemfile`. When a new version of the engine has other versions, write those lines again.

A game whose `Gemfile` has the engine's gems alone, and whose `Gemfile.lock` has a platform from [`lock --add-platform`](#build-for-another-system), needs a server when a compiled gem of the engine changes version. Until then, the build stops with `Your current platform (arm64-darwin-25) is not included in the lockfile's platforms`, since `install --local` has this computer's build of the gem alone. With a network, have the engine run `fledge bundle lock` in the game's folder, which keeps the platform. With no network, delete the game's `Gemfile.lock`, and add the platform again later.

> [!WARNING]
> When RubyGems.org has a gem of the same name and version as one of the engine's, with other contents, Bundler stops with `Bundler found mismatched checksums` once a person adds a gem to a game that has a `Gemfile.lock`. Give a gem that you don't publish a name that no gem on RubyGems.org has.

## Run a game while you make it

To try a change, [build the game](#build-a-game-from-inside-the-engine), and run the app in the output folder.

A person can also run a game from its folder, once the engine has built it, when each `.gem` file that the engine put in the game's `vendor/cache` is the one that the gem's author published. Some aren't:

- **`rdoc` and `nkf`, at the versions that Ruby carries,** in any engine. Ruby's `.gem` file of each differs from the one on RubyGems.org. An engine with `irb` has `rdoc`, which `irb` depends on.
- **Each gem with compiled code,** in a Mac engine that you sign, which has [signed `.gem` files](signing.md#the-gem-files-in-a-signed-mac-app).

When the game has one of these, don't run it from its folder. `Gemfile.lock` has the published SHA-256, so `fledge bundle install` stops with `Bundler found mismatched checksums`, and `fledge bundle exec` doesn't find the gem. Build the game, and run the app.

When the game has none of them, have the engine run its `fledge` twice in the game's folder:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge bundle install --no-cache
$ fledge bundle exec ruby main.rb
```
<!-- SPDX-SnippetEnd -->

The first installs the game's gems in the person's cache. Run it with a network, since Bundler can download a gem that Ruby carries, and again after the `Gemfile` changes. It compiles each gem with an extension that came as source, so it needs [a compiler](native-gems.md#compile-from-source) for one, though a build takes the engine's compiled gem. Keep `--no-cache`: without it, Bundler deletes from `vendor/cache` each `.gem` file that the game doesn't use, and stops at a gem that Ruby carries.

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
$ cp ../engine-cache/fledge/runtimes/fledge-*.tar.gz downloads
$ fledge build
```
<!-- SPDX-SnippetEnd -->

The first build fills an empty cache with the files for this platform, and the last one puts `downloads` in the engine. To carry another platform's too, build something for it with the same `XDG_CACHE_HOME` before you copy, and copy the cache's `tools` folder too when a gem compiles for it, or for a windowed Mac app built on Linux or Windows. If git ignores `downloads`, list it in the engine's [`ship-ignored`](../reference/fledge-kdl.md#ship-ignored). Collect the files again when you upgrade Fledge.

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

## Move from `--from`

If your engine runs `fledge build --from`, which `fledge` refuses, change it to an ordinary build:

1. Run [the script](#build-a-game-from-inside-the-engine) where the engine ran `fledge build --from`.
2. Write in each game's `fledge.kdl` what `--from` took from the engine: `system-libraries`, `system-typelibs`, and the rest of what its gems need of a system, `accept-additional-license-obligations`, `macos { minimum-version }`, and `ruby`.
3. [Carry the downloads](#build-with-no-network), so that a game still builds without a network.
