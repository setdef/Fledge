<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: CC-BY-SA-4.0
-->
# Pop Example

The smallest game written with Lota: dots appear, you click or tap them, and a number counts how many you popped.

Lota (github.com/setdef/Lota) is a Ruby library for 2D games, built on the engine of LÖVE and SDL3. A game written with it is a folder of Ruby, and Fledge turns that folder into an app on each desktop and, with Lota's startup files, on iPhone, iPad, and Android. Pop is the least a Lota game can be, so that whatever goes wrong while you try it is about Lota and Fledge, not about the game.

## What it shows

- **A game that is only Ruby.** [`game/main.rb`](game/main.rb) draws circles and reads clicks, and [`game/conf.rb`](game/conf.rb) names the window. [`main.rb`](main.rb) starts the game as Lota's own fuser does. No file in the folder is C, Objective-C, Swift, Java, or Kotlin.
- **A gem that is not on RubyGems.org** ([Ship gems from private servers, git, and folders](../../docs/how-to/gem-sources.md)).
- **A framework's own host on a phone.** SDL3 owns a phone's screen and starts the app its own way, so Lota brings the startup files that run Ruby inside SDL. `fledge.kdl`'s `ios` and `android` nodes give the folder of those files and the gem it is in, `host "ext/lota/phone/host/ios" gem=lota`, and `fledge ios project` and `fledge android project` copy them from Lota's gem over the project each writes ([Use a host that a gem ships](../../docs/how-to/phones.md#use-a-host-that-a-gem-ships)). You neither write nor copy them.
- **A game that says it is running.** Each dot that appears prints a line on standard error, such as `Pop: 3 dots, 0 popped`, which a phone's system log shows, since a phone gives an app no environment variable to end it with. The score line on standard output is the one a desktop's check reads.
- **A windowed app.** `kind windowed` in `fledge.kdl` makes a double-clickable app on each desktop, with no console.

## Get Lota

Lota's source and gems are under the AGPL-3.0-or-later, or a commercial license from setdef; a game built with Lota is distributed under one of them. This example's own files are MIT-0, so you can start your game from them.

Lota isn't on RubyGems.org, so this example's [`Gemfile`](Gemfile) takes it from a clone of its repository in `tmp/lota` of Fledge's repository, and `bundle install` stops until the clone is there. In the top folder of Fledge's repository, run:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```sh
sh .github/scripts/lota-pop.sh examples/lota_pop
```
<!-- SPDX-SnippetEnd -->

The script clones Lota 0.8.0 and gets what LÖVE's engine builds with on your system. It needs Git, and on some systems more:

| System | What the script needs or does |
| --- | --- |
| macOS | It downloads LÖVE's frameworks. |
| Linux | Ruby 4.1 with Bundler, to build LÖVE's libraries, and the Ubuntu packages Lota lists for its build. |
| Windows | Run it from Git Bash, with RubyInstaller's Ruby 4.1 and its MSYS2 tools ([Lota's Windows guide](https://github.com/setdef/Lota/blob/v0.8.0/doc/guide/windows.md)), CMake, and Ninja on your `PATH`. |

> [!WARNING]
> On Linux, the script installs the missing Ubuntu packages with `apt-get` without asking, when you run it as root or `sudo` asks you for no password. Otherwise it names them and stops.

## Run it with Ruby

Lota needs Ruby 4.1. Bundler compiles nothing for a gem it takes from a folder, so after you [get Lota](#get-lota), compile it in its clone with the Ruby you run the game with, as [Lota's development guide](https://github.com/setdef/Lota/blob/v0.8.0/doc/contributors/development.md#try-a-checkout-in-a-game) says. The build needs CMake on your `PATH` and a C++ compiler. From the top folder of Fledge's repository:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```sh
(cd tmp/lota && bundle install && bundle exec rake compile)
cd examples/lota_pop
bundle install
bundle exec ruby main.rb
```
<!-- SPDX-SnippetEnd -->

A window opens with a score and dots that appear one a second, up to five. Click a dot to pop it. `POP_QUIT_AFTER=10 bundle exec ruby main.rb` quits after ten seconds and prints how many you popped, for a check that nobody watches.

## Build it with Fledge

[Get Lota](#get-lota), and put `fledge` on your `PATH`, as [Install Fledge](../../docs/how-to/install-fledge.md) says. A desktop build compiles LÖVE's engine and Lota's extension for the app's Ruby, so it needs CMake on your `PATH` and a C++ compiler ([Ship gems with C extensions](../../docs/how-to/native-gems.md#compile-from-source)). Then, in the top folder of Fledge's repository, build Pop by its path:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```sh
fledge build examples/lota_pop
```
<!-- SPDX-SnippetEnd -->

On each system, the same command builds that system's app. A phone's project has a command of its own, and a clone laid out for a phone. Get it with this command, which also needs `curl` and Ruby's `gem`, and run the one in [Get Lota](#get-lota) again before your next desktop build:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```sh
sh .github/scripts/lota-pop.sh examples/lota_pop phone
```
<!-- SPDX-SnippetEnd -->

Then write the project:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```sh
fledge ios project examples/lota_pop
fledge android project examples/lota_pop
```
<!-- SPDX-SnippetEnd -->

Lota's phone engines come prebuilt with its release, and Lota pins them, so a phone build compiles no SDL3 and none of LÖVE. Lota pins its extension prebuilt too, but only for the phone Ruby of one Fledge release. Under any other phone Ruby, such as that of a later release, the build stops and asks for Rice, the C++ library that Lota's extension compiles with, and for CMake on your `PATH`. The script's `phone` run unpacks Rice 4.12.0, which Lota pins, into `vendor/cache`, which `fledge ios project` and `fledge android project` never put in the app. Name it in the gem's build option:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```sh
export BUNDLE_BUILD__LOTA="--with-rice-dir=$PWD/examples/lota_pop/vendor/cache/rice-4.12.0"
fledge android project examples/lota_pop
```
<!-- SPDX-SnippetEnd -->

Run `./gradlew assembleDebug` in `dist/Pop-android` to build the Android app. Lota 0.8.0's iOS host is for the iOS runtime of Fledge v0.16.0, whose Ruby is not a framework, so `fledge ios project` of a later release stops until Lota has a host for it ([setdef/Lota#1](https://github.com/setdef/Lota/issues/1)). [Build for iPhone and Android](../../docs/how-to/phones.md) says what each project needs and how to sign and submit it.

## Read the code

- [`game/main.rb`](game/main.rb): the dots, the score, and the click.
- [`game/conf.rb`](game/conf.rb): the window's title and size.
- [`main.rb`](main.rb): the three lines that start the game.
- [`fledge.kdl`](fledge.kdl): the app's name and identifier, and the two hosts.

## Use this example if you need to

- Start a Lota game that ships through Fledge: copy this folder, give `fledge.kdl` your own `name` and `identifier`, and replace `game/`.
- See how a gem that is not on RubyGems.org, and a framework that brings its own phone host, go through Fledge.

[Read the source code →](game/main.rb)
