# Tutorial: ship a command-line tool

In this tutorial we write a two-line Ruby program, build it into an app with Fledge, and run that app the way someone without Ruby would. Along the way we give it a proper name, add a gem, build it for another platform, and get it ready to hand over.

You need:

- a computer running Linux, macOS on Apple silicon, or Windows;
- `fledge`, installed as [Install Fledge](how-to/install-fledge.md) shows: with the Ruby of the next item, `gem install fledge` does it;
- Ruby 4.1, the Ruby of Fledge's runtimes, to run the program before we build it, and to lock the gem we add with Bundler. [Installing Ruby](https://www.ruby-lang.org/en/documentation/installation/) lists the ways to install Ruby, and [Ruby's downloads page](https://www.ruby-lang.org/en/downloads/) has the source of its releases and previews. On Windows, use a release of Ruby 4.1 from RubyInstaller. While it has none, use the x64 or ARM64 build of [`rubyinstaller-head`](https://github.com/oneclick/rubyinstaller2/releases/tag/rubyinstaller-head), its daily build of Ruby's master, and check that `ruby -v` prints 4.1: the build becomes 4.2 without notice when Ruby's master does.

The [platforms reference](reference/platforms.md#every-desktop) lists the rest of what a build can need, such as a compiler for a gem with a C extension.

The commands and output here are from x86-64 Linux. On another platform, file names end in that platform's name instead of `x86_64-linux`, a Windows app is a `.zip` with `greet.exe` in it, and the shell commands are your system's.

If you get stuck, ask on [the Fledge forum](https://forum.setdef.com/c/fledge). Paste the command you ran and everything it printed.

## Write the program

Make a folder for the project, and a program in it:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ mkdir greet
$ cd greet
```
<!-- SPDX-SnippetEnd -->

Save this as `main.rb`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
name = ARGV.first || "world"
puts "Hello, #{name}!"
```
<!-- SPDX-SnippetEnd -->

Run it with your Ruby, so we know what it should do:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ ruby main.rb Ada
Hello, Ada!
```
<!-- SPDX-SnippetEnd -->

This is the program we'll ship, unchanged: the app runs `main.rb` as `ruby main.rb` does.

## Build the app

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge build
Downloading SHA256SUMS from https://github.com/setdef/Fledge/releases/download/v0.35.0
Downloading fledge-kit-0.35.0-x86_64-linux.tar.gz from https://github.com/setdef/Fledge/releases/download/v0.35.0
...
/home/you/greet/dist/Greet-x86_64-linux.tar.gz
```
<!-- SPDX-SnippetEnd -->

The downloads are the slow part, and the `...` stands for the second one. A Fledge runtime is a complete Ruby, built to run from any folder, and fledge puts it together from two downloads: a kit of what Fledge adds, from Fledge's GitHub release, and the ruby that [Outfit](https://github.com/outfit-rb/builds) built, from Outfit's. It checks the kit's SHA-256 against the release's `SHA256SUMS`, and the ruby's against the one the kit gives, and keeps both in `~/.cache/fledge`. Later builds reuse them, and a later Fledge on the same ruby downloads only its kit. On a slow connection, fledge also says every so often how much of a file has arrived.

The last line is the only one on standard output: the absolute path of each file fledge wrote that you would hand to someone. Everything else is on standard error, so a script can read the paths alone.

Let's see what is in `dist`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ ls dist
CACHEDIR.TAG        Greet-x86_64-linux.tar.gz
Greet-x86_64-linux  Greet-x86_64-linux.tar.gz.sha256
```
<!-- SPDX-SnippetEnd -->

- `Greet-x86_64-linux` is the app: a folder that holds the program, the project, and the runtime.
- `Greet-x86_64-linux.tar.gz` is that folder packed for sending.
- `Greet-x86_64-linux.tar.gz.sha256` holds the archive's SHA-256, so the person you send it to can check it arrived whole.
- `CACHEDIR.TAG` marks `dist` as a folder of build output, so that backups skip it, and so that the next build leaves it out of the app.

## Run it as someone without Ruby would

Unpack the archive somewhere else, and run the program in it with an environment that has no Ruby: `env -i` empties the environment, and `PATH=/usr/bin:/bin` leaves only the system's programs.

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ mkdir -p /tmp/elsewhere
$ tar -xzf dist/Greet-x86_64-linux.tar.gz -C /tmp/elsewhere
$ env -i PATH=/usr/bin:/bin /tmp/elsewhere/Greet-x86_64-linux/Greet Ada
Hello, Ada!
```
<!-- SPDX-SnippetEnd -->

That is the whole app. It works from any folder, on any computer of the same platform, whether it has a Ruby or not, and any Ruby it does have changes nothing in it.

## Give it a proper name

There is a problem: the program is called `Greet`. Fledge named the app for the project's folder, camelized, as Bundler names a gem's module. That suits a windowed app, but people type a command-line tool's name, and they expect `greet`.

How an app presents itself is what `fledge.kdl` is for. Save this in the project's folder, beside `main.rb`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
name "greet"
version "1.0.0"
```
<!-- SPDX-SnippetEnd -->

Build again:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge build
/home/you/greet/dist/greet-x86_64-linux.tar.gz
```
<!-- SPDX-SnippetEnd -->

No download this time. The app, its folder, and its program are now all `greet`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ tar -xzf dist/greet-x86_64-linux.tar.gz -C /tmp/elsewhere
$ env -i PATH=/usr/bin:/bin /tmp/elsewhere/greet-x86_64-linux/greet
Hello, world!
```
<!-- SPDX-SnippetEnd -->

The old `Greet` build is still in `dist`; fledge replaces only a build of the same name. Delete it whenever you like.

Look inside the app folder:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ ls /tmp/elsewhere/greet-x86_64-linux
app  bin  fledge.cfg  greet  include  lib  libexec  notices
```
<!-- SPDX-SnippetEnd -->

- `greet` is the program a person runs: Fledge's launcher, renamed for the app.
- `app` holds a copy of your project: `main.rb` and `fledge.kdl`.
- `fledge.cfg` tells the launcher what to run.
- `bin`, `include`, `lib`, and `libexec` are the runtime's Ruby, and the gems.
- `notices` holds the licenses and notices of everything in the runtime.

The app takes the project's folder, so anything you leave there ships too, unless git ignores it. Once the project is in a git repository, list scratch files, and files with passwords in them, in its `.gitignore`: each build leaves them out, and says so. [The project's files](reference/built-app.md#the-projects-files) covers the rest.

Here is what the launcher reads:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ cat /tmp/elsewhere/greet-x86_64-linux/fledge.cfg
# Written by fledge build 0.37.10 for x86_64-linux: what this app's program runs.
# Main program: greet
# Needs glibc 2.28 or newer, the newest any of its compiled files needs.
entry = main.rb
```
<!-- SPDX-SnippetEnd -->

The launcher starts Ruby on `app/main.rb`, as `ruby main.rb` starts it. The `glibc` line is for you: this app runs on any x86-64 Linux with glibc 2.28 or newer, such as Debian 10, AlmaLinux 8, and Ubuntu 20.04, and the releases after them. A gem whose compiled code needs a newer glibc raises that line, and fledge warns you when it does.

Before we go on, predict: if `main.rb` raised an exception, what would the person running `greet` see, and what exit status would their shell get? Try it with `raise "oops"` at the end of `main.rb`, build, and run. You'll find what `ruby main.rb` gives you: Ruby's message and backtrace, and status 1. The app's exit status is the program's, so scripts that call `greet` can rely on it. Take the `raise` out again before you go on.

## Use a gem

Most programs need gems. Let's color the greeting with [Rainbow](https://rubygems.org/gems/rainbow). A project's gems are listed in its `Gemfile`. Save this as `Gemfile`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
source "https://rubygems.org"

gem "rainbow"
```
<!-- SPDX-SnippetEnd -->

And use it in `main.rb`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
require "rainbow"

name = ARGV.first || "world"
puts Rainbow("Hello, #{name}!").green
```
<!-- SPDX-SnippetEnd -->

`fledge` carries Bundler, so lock the project's gems with `fledge bundle lock`, and build:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge bundle lock
Writing lockfile to /home/you/greet/Gemfile.lock
Fetching gem metadata from https://rubygems.org/.
Resolving dependencies...
$ fledge build
Downloading rainbow-3.1.1.gem from https://rubygems.org/
/home/you/greet/dist/greet-x86_64-linux.tar.gz
```
<!-- SPDX-SnippetEnd -->

Bundler writes `Gemfile.lock`, which holds every gem's exact version, the platforms the lockfile covers, a checksum for each gem from a gem server, and the commit of each gem from git. It ends with `BUNDLED WITH 4.1.4`, the Bundler of every Fledge desktop runtime, and so of the app.

fledge ships the gems of the `Gemfile`'s default group, the ones outside every `group`, at the versions `Gemfile.lock` has. It downloaded Rainbow's `.gem` file, checked it against the SHA-256 in `Gemfile.lock`'s `CHECKSUMS` section, and installed it into the app as RubyGems would, and it keeps the file in `~/.cache/fledge` for later builds. It never copies the gem your Ruby installed: a gem with a C extension compiles for the app's Ruby, so fledge installs every gem from its `.gem` file. The app's `fledge.cfg` now has a `gemfile` line, so the launcher sets up the `Gemfile`'s gems as `bundle exec` sets them up, and the program prints its greeting in green, with no Ruby on the computer.

> **With your own Bundler:** `bundle lock` writes a `Gemfile.lock` too. The app runs with the Bundler it lists under `BUNDLED WITH`, as `bundle exec` does. When `Gemfile.lock` lists one other than the runtime's, fledge ships that Bundler in the app too, and needs its checksum in `Gemfile.lock`. [The Bundler version](how-to/gem-sources.md#the-bundler-version) covers that case.

A gem with a C extension takes one more thing: a compiler, on the computer that builds. See [Ship gems with C extensions](how-to/native-gems.md).

## Build it for another platform

Our app runs on Linux, and many of the people we'd hand it to have Windows. We don't need a Windows computer to build for them. Give `fledge build` the platform's name with `--target`. If you are on Windows yourself, write `x86_64-linux` in place of `x64-mingw-ucrt`, and build for Linux:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge build --target x64-mingw-ucrt
...
/home/you/greet/dist/greet-x64-mingw-ucrt.zip
```
<!-- SPDX-SnippetEnd -->

The `...` stands for two downloads. An app holds the Ruby of the platform it's for, so fledge fetched the parts of Windows' runtime, and it keeps them for later builds as it keeps ours. Look inside this app's folder:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ ls dist/greet-x64-mingw-ucrt
app  fledge.cfg  greet.exe  notices  ruby
```
<!-- SPDX-SnippetEnd -->

Notice what changed and what didn't. The program is `greet.exe`, and Windows' Ruby is in a folder named `ruby`, but `app` holds the same project. Our Linux app is still in `dist`, since each file's name has its platform in it.

We can't run `greet.exe` on Linux, so try an app on its own system before you hand it out. [Which computer builds an app](explanation/how-fledge-works.md#which-computer-builds-an-app) explains why this works, and what it can't do.

## Hand it over

Send the archive and its `.sha256` file. The person you send them to checks the archive, unpacks it, and runs the program:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ sha256sum -c greet-x86_64-linux.tar.gz.sha256
greet-x86_64-linux.tar.gz: OK
$ tar -xzf greet-x86_64-linux.tar.gz
$ ./greet-x86_64-linux/greet Ada
Hello, Ada!
```
<!-- SPDX-SnippetEnd -->

On macOS the check is `shasum -a 256 -c`, and on Windows, `Get-FileHash` in PowerShell prints the hash to compare.

To put `greet` on the person's `PATH`, so that they type `greet` and not its folder, see [Install a console app by hand](how-to/install-a-console-app.md).

## What's next

You can now build a Ruby program into an app, rename it with `fledge.kdl`, ship its gems, build it for another platform, and check the result without a Ruby. Next, [make a windowed app](how-to/windowed-app.md) with an icon and installers, [build your app for every platform](how-to/every-platform.md), Macs included, or browse [the guides](how-to/README.md).
