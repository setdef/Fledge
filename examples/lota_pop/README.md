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

## Run it with Ruby

Lota needs Ruby 4.1. In this folder:

```sh
bundle install
bundle exec ruby main.rb
```

A window opens with a score and dots that appear one a second, up to five. Click a dot to pop it. `POP_QUIT_AFTER=10 bundle exec ruby main.rb` quits after ten seconds and prints how many you popped, for a check that nobody watches.

## Build it with Fledge

Install Fledge as the README's [Installation](../../README.md#installation) says, in a `Gemfile` of a folder of its own outside this one, and build Pop by its path:

```sh
bundle exec fledge build ~/Fledge/examples/lota_pop
```

On each system, the same command builds that system's app. A phone's project has a command of its own:

```sh
bundle exec fledge ios project ~/Fledge/examples/lota_pop
bundle exec fledge android project ~/Fledge/examples/lota_pop
```

Lota's phone engines come prebuilt with its release, and Lota pins them, so a phone build compiles no SDL3 and none of LÖVE. Lota pins its extension prebuilt too, but only for the phone Ruby of one Fledge release. Under any other phone Ruby, such as the one a build of this checkout uses, the build stops and asks for Rice, the C++ library that Lota's extension compiles with, and for CMake on your `PATH`. The phone script of `.github/scripts/lota-pop.sh` unpacks Rice 4.12.0, which Lota pins, into `vendor/cache`, which `fledge ios project` and `fledge android project` never put in the app. Name it in the gem's build option:

```sh
export BUNDLE_BUILD__LOTA="--with-rice-dir=$HOME/Fledge/examples/lota_pop/vendor/cache/rice-4.12.0"
bundle exec fledge android project ~/Fledge/examples/lota_pop
```

Run `./gradlew assembleDebug` in `dist/Pop-android` to build the Android app. Lota 0.8.0's iOS host is for the iOS runtime of Fledge v0.16.0, whose Ruby is not a framework, so `fledge ios project` stops on a runtime of this checkout until Lota has a host for it (issue 164). [Build for iPhone and Android](../../docs/how-to/phones.md) says what each project needs and how to sign and submit it.

## Read the code

- [`game/main.rb`](game/main.rb): the dots, the score, and the click.
- [`game/conf.rb`](game/conf.rb): the window's title and size.
- [`main.rb`](main.rb): the three lines that start the game.
- [`fledge.kdl`](fledge.kdl): the app's name and identifier, and the two hosts.

## Use this example if you need to

- Start a Lota game that ships through Fledge: copy this folder, give `fledge.kdl` your own `name` and `identifier`, and replace `game/`.
- See how a gem that is not on RubyGems.org, and a framework that brings its own phone host, go through Fledge.

[Read the source code →](game/main.rb)
