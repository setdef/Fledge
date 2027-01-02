# Ship gems from private servers, git, and folders

fledge takes each gem it ships from wherever `Gemfile.lock` says it comes from: a gem server, a git repository, or a folder. This guide covers what each needs.

Fledge reads the lockfile as `bundle install --frozen` would. When the `Gemfile` has moved past it, or a gem it needs is missing, fledge says so in Bundler's words, and you run `fledge bundle lock` and build again.

## Run Bundler with fledge

`fledge bundle` is the Bundler of the `fledge` app, on its Ruby, so you can lock a project's gems on a computer with no Ruby. It takes every word after `bundle`, `--help` among them, and exits with Bundler's status. Run it in the project's folder:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge bundle lock
$ fledge bundle add rainbow --skip-install
$ fledge bundle update rainbow
```
<!-- SPDX-SnippetEnd -->

What it writes is the `Gemfile.lock` Bundler writes, so a developer with Ruby 4.1 and Bundler can run the same commands as `bundle` and get the same lockfile.

`fledge build` doesn't need the gems installed. A command that installs them, such as `fledge bundle install`, puts them in the `bundle` folder of [fledge's cache](install-fledge.md#upgrade-or-remove-it), never into the `fledge` app, and looks for installed gems only there. A gem with a C extension needs [a compiler](native-gems.md) to install.

Your `BUNDLE_` variables and Bundler's settings files apply, as they do to `bundle`. Another Ruby's variables, those that start with `RUBY` or `GEM_`, and `GEMRC`, don't reach it.

## Gems from a gem server

fledge checks every gem it ships against the SHA-256 in the lockfile's `CHECKSUMS` section. Bundler 4 writes checksums for a new lockfile. For an older lockfile, add them:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge bundle lock --add-checksums
```
<!-- SPDX-SnippetEnd -->

fledge looks for each `.gem` file, in order, in the project's `vendor/cache`, in RubyGems' caches, and in its cache, and uses the first whose SHA-256 matches. Otherwise it downloads the file from the server the lockfile lists. A file whose SHA-256 differs from the lockfile's is refused, wherever it came from. The Fledge in an app makes one exception, for [that app's own gems](../reference/fledge-kdl.md#what-a-build-takes-from-the-app).

### A private server

fledge logs in to a server with the credentials Bundler has for it, so a project that installs with Bundler builds with fledge:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge bundle config set --local gems.example.com USER:PASSWORD
```
<!-- SPDX-SnippetEnd -->

Bundler also reads them from an environment variable named for the host, such as `BUNDLE_GEMS__EXAMPLE__COM`. fledge sends the credentials only to that host, and never prints them. When the server refuses, fledge says whether it had a login, and how to set or check one.

### No network, or a gem no server has

Put the `.gem` files in the project's `vendor/cache`, as `fledge bundle cache --all-platforms` does, and fledge takes them from there. `vendor/cache` stays out of the app's copy of the project.

`fledge bundle lock` leaves the checksum of a gem that no server has empty, and `fledge build` refuses such a lockfile. Have Bundler install the project's gems from `vendor/cache`, which writes the checksum of each:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ BUNDLE_NO_BUILD_EXTENSION=1 fledge bundle install --redownload
```
<!-- SPDX-SnippetEnd -->

In PowerShell, set the variable first, with `$env:BUNDLE_NO_BUILD_EXTENSION = 1`. It has Bundler compile nothing. With `--local` too, Bundler doesn't ask a server. Every gem then has to be in `vendor/cache`, also one that Ruby carries, such as `erb`, when a gem of yours depends on it, or Bundler stops with `Missing gem file`. Bundler hashes only the gems it installs, those for your computer, and can lock another platform's `.gem` file there with no checksum, so keep none of a gem that no server has.

A version that only a Ruby ships, as a default gem, is one no server holds, and the lockfile can have no checksum for it. fledge says so; pin the gem in the `Gemfile` to a released version, and lock again.

## Gems from git

fledge takes a git gem at the full commit the lockfile locks, never at a branch's newest commit, and clones the repository into its cache. It needs `git` on `PATH`. A gem whose `Gemfile` line asks for `submodules: true` gets them, at the commits the repository locks. The app holds the gem where Bundler keeps git gems, so `bundle exec` in the app finds it there.

## Gems from a folder

A gem from a folder (`path:` in the `Gemfile`) ships with the project when the folder is inside the project, less what git ignores there. One with a C extension compiles for the runtime's Ruby, wherever it is, and the compiled files replace any you compiled for your Ruby.

A gem from a folder outside the project ships where Bundler looks for its copy, in `vendor/cache`. fledge takes the gem from the project's `vendor/cache` when you keep a copy there, or else from the folder in the `Gemfile`'s `path:`. The path must end in the folder's name, since the copy takes that name: `path: "../my-gem"` works, and `path: ".."` does not.

## What ships of a gem from git or a folder

Under `bundle exec`, a gem from git runs from Bundler's checkout of its repository, and a gem from a folder runs in that folder, so its Ruby can read any file there, such as data it opens through `__dir__`, whether its gemspec lists the file or not. fledge ships the gem's folder the same way, less:

- for a gem from a folder outside the project, what git ignores in that folder, such as a `.env` or a log. The build says what it left out;
- `.git`;
- `.bundle`, `vendor/bundle`, and `vendor/cache`, Bundler's folders at the gem's top, which no gem's Ruby reads under `bundle exec`, and [`vendor/fledge`](compile-once-on-a-mac.md), all of which fledge leaves out of the project's copy too;
- a CMake build tree, a folder that holds `CMakeCache.txt`, such as the `build` folder a gem's `extconf.rb` has CMake configure;
- a folder that holds a `CACHEDIR.TAG`, as Cargo's `target` does;
- on Linux, a copy of a library the gem's compiled files load: a file of the same name elsewhere in the folder, such as one a dependency's build leaves beside the library it installed, when the compiled file's run path leads to the other.

A shared library that git ignores, or that is in a build tree or a tagged folder, still ships when the gem's compiled files load it, and so does one that fledge's compile of the gem left there for its Ruby to open; a file the gemspec lists, or one under its require paths, always ships. So when a gem needs a file git ignores, such as data a task built, list it in the gemspec's `files`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
# Git ignores data/table.bin, so git ls-files doesn't give it.
spec.files = `git ls-files -z`.split("\x0") + ["data/table.bin"]
```
<!-- SPDX-SnippetEnd -->

A gem inside the project ships with the project, by [the project's rules](../reference/built-app.md#the-projects-files): less what git ignores, whatever the gemspec lists, but with the files fledge compiled and the libraries they load. List another ignored file it needs in [`ship-ignored`](../reference/fledge-kdl.md#ship-ignored).

fledge compiles a gem's extension in a copy of its folder. The copy leaves out `.git`, Bundler's folders, CMake build trees, and folders that hold a `CACHEDIR.TAG`, and keeps the copies of libraries. So a CMake build tree you made in the gem's folder doesn't stop the build: CMake refuses to configure a tree anywhere but where it made it, and the build makes a tree there, as `gem install` would.

## Which gems ship

fledge ships the gems of your `Gemfile`'s default group, the ones outside every `group`, at the versions `Gemfile.lock` has, and what they depend on. A `gemspec` line puts your gem in the default group, so its runtime dependencies ship and its development dependencies don't. That is what `gem install` gives the people who install a gem. Every other group stays out, whatever its name, and the build says which:

```
Leaving out the gem groups development, test. If the app needs any of them, run fledge bundle config set --local with development test, keeping only the ones it needs, and build again.
```

The note lists a group only when the app lacks one of its gems: a gem that also ships through another group is in the app. Its command also names the groups `with` has already, since `bundle config set` replaces the setting, and leaves out groups that `without` lists, which Bundler refuses to list in both.

Bundler's settings choose otherwise:

- A group that `with` lists ships as well: `fledge bundle config set --local with tools`. To keep one in for a single build, set `BUNDLE_WITH`, as in `BUNDLE_WITH=tools fledge build`.
- A group that `without` lists stays out, the default group included.
- When `only` lists groups, the app gets those in place of the default group. A group that only `with` lists then stays out, as under `bundle exec`.
- An optional group (`group :tools, optional: true`) ships when `with` lists it.

Whatever the group, a gem limited to other platforms, such as `platforms: :windows`, ships only in that platform's app, and a gem the runtime's Ruby already has, at the same version, is the runtime's.

The app's `.bundle/config` carries these choices, so `bundle exec` inside the app sets up the same gems. A program that requires a gem of a left-out group raises `LoadError` in the app, though `bundle exec` on your computer loads it.

### A gem that holds a whole app

Some projects publish an app as a gem, [written by Fledge](packages.md), so that `gem install` gives people its commands. The gem holds the whole app, a Ruby included, and its library can't be required. When your app gets such a gem, the build warns of it and goes on:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```text
fledge build: warning: alibi 1.2.3 (x86_64-linux-gnu) holds a whole app, with a Ruby, and MyApp will have all of it. A require of alibi's library stops with a LoadError. If MyApp needs the library, use the gem that alibi's project publishes it as, under another name, if there is one. If MyApp doesn't run alibi's commands, move alibi to a Gemfile group that doesn't ship.
```
<!-- SPDX-SnippetEnd -->

What to do depends on what your app uses:

- **The library:** put the gem that has it in your `Gemfile` in place of this one. The project that publishes the app can tell you whether there is one, and its name.
- **The commands, when the app runs:** keep the gem. The warning stays.
- **The commands, only while you work on the app,** as with `gem "fledge"`: move the gem to a group that doesn't ship, such as `development`.

When another gem of your app depends on this one, the warning says which. This one then ships for as long as the other does.

## The Bundler version

When `Gemfile.lock` says `BUNDLED WITH` a version other than the runtime's Bundler, the app ships that Bundler and runs with it, as `bundle exec` would. Its checksum must be in the lockfile too, which Bundler writes only for a Bundler it installed as a gem: run `fledge bundle install`, which installs that Bundler and records its checksum. A Bundler before 4.0.11 records none, so for one, run `fledge bundle update --bundler`, which locks the latest Bundler.
