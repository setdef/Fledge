# Make your app smaller

An app that `fledge build` writes holds three things: the runtime, a copy of the project, and the project's gems. This guide covers each way to keep the copy and the gems to what your program needs, and what each way costs. The runtime ships whole, as [What you can't leave out](#what-you-cant-leave-out) says.

The examples carry on with the `greet` project from [the tutorial](../tutorial.md): a `main.rb` that prints a green greeting with Rainbow, a `Gemfile` with `rainbow` and `fledge` in it, and a `fledge.kdl` with `name "greet"` in it. The commands and output are from x86-64 Linux.

## Keep files out of the project's copy

fledge copies the project's folder into the app's `app` folder, and leaves out what git ignores, `.git`, Bundler's folders, and the folders builds wrote to. Everything else ships, tests and notes included. [The project's files](../reference/built-app.md#the-projects-files) has the whole list, and what happens outside a git repository.

### Files git doesn't track

List in `.gitignore` what isn't part of the project. With `greet` in a git repository, a `.env` in its folder, and notes in `notes`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ printf '.env\n/dist/\n/notes/\n' > .gitignore
$ bundle exec fledge build
Compiling native gems for x86_64-linux with the runtime's Ruby
Building native extensions. This could take a while...
Writing the gems' executables for x86_64-linux
Leaving out what git ignores: .env and notes/. If the app needs one, name it in fledge.kdl, as in ship-ignored "public/assets"
/home/you/greet/dist/greet-x86_64-linux.tar.gz
```
<!-- SPDX-SnippetEnd -->

Read that line before you hand the app to someone: an app that needs one of those files works in your folder and fails on their computer. To ship a file git ignores, such as the assets another project's build writes in `public/assets`, list it in that project's `fledge.kdl`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
name "Cool App"
ship-ignored "public/assets"
```
<!-- SPDX-SnippetEnd -->

[ship-ignored](../reference/fledge-kdl.md#ship-ignored) says what it takes.

### Folders git tracks, or a project outside git

Git never ignores a file it tracks, so `.gitignore` can't keep tracked files out, such as tests. Leave those in the app, or move them out of the project's folder.

For a folder whose files a tool writes and can write again, such as `tmp`, `log`, or `coverage`, a `CACHEDIR.TAG` keeps it out whether or not git knows of it. Begin it with the signature the [Cache Directory Tagging Specification](https://bford.info/cachedir/) gives:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ printf 'Signature: 8a477f597d28d172789f06886806bc55\n' > tmp/CACHEDIR.TAG
```
<!-- SPDX-SnippetEnd -->

Build again, and the app's copy of the project has no `tmp`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ bundle exec fledge build
Compiling native gems for x86_64-linux with the runtime's Ruby
Building native extensions. This could take a while...
Writing the gems' executables for x86_64-linux
Leaving out what git ignores: .env and notes/. If the app needs one, name it in fledge.kdl, as in ship-ignored "public/assets"
/home/you/greet/dist/greet-x86_64-linux.tar.gz
$ ls -A dist/greet-x86_64-linux/app
.bundle
.gitignore
Gemfile
Gemfile.lock
fledge.kdl
main.rb
```
<!-- SPDX-SnippetEnd -->

> [!WARNING]
> Backup tools that honor the tag, such as Borg, restic, and GNU tar with `--exclude-caches`, leave a tagged folder out of your backups too. Tag only a folder whose files a tool can make again. Move anything else you don't want to ship, such as notes or drafts, out of the project's folder.

## Leave gem groups out

fledge ships every gem `bundle exec` would set up, the `development` and `test` groups included. A group stays out only when it is listed in Bundler's `without` setting, as [Which gems ship](gem-sources.md#which-gems-ship) says.

`bundle config set --local without` leaves the group out of the bundle on your computer as well, so `bundle exec rake test` there no longer has the test gems. To leave a group out of one build alone, set `BUNDLE_WITHOUT` for that command:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ BUNDLE_WITHOUT=development:test bundle exec fledge build
```
<!-- SPDX-SnippetEnd -->

The app's `.bundle/config` holds the setting, so `bundle exec` inside the app sets up the same gems.

## Build with Fledge from a separate Gemfile

With `gem "fledge"` in the project's `Gemfile`, as the tutorial has it, Fledge is one of the app's gems. fledge ships it in the app, and from GitHub that is Fledge's whole repository, with its documentation, examples, and tests. It ships every gem Fledge depends on too: `kdl`, which reads `fledge.kdl`, and the gems `kdl` needs. Your program loads none of them.

Their requirements also hold two of your program's gems back. `kdl` 2.2 requires `bigdecimal` 3.1 and `base64` 0.2, older than the versions the runtime's Ruby has, and Bundler resolves all of a project's gems together, so it locks the older versions for your program as well. `bigdecimal` is a C extension, so fledge compiles it for the app at every build, on every platform you build for, a phone's included.

Here is the tutorial's app, built with Fledge in its `Gemfile`. fledge compiles `bigdecimal`, and the app's gems include Fledge, `kdl`, and both versions of `bigdecimal` and `base64`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ bundle exec fledge build
Compiling native gems for x86_64-linux with the runtime's Ruby
Building native extensions. This could take a while...
Writing the gems' executables for x86_64-linux
/home/you/greet/dist/greet-x86_64-linux.tar.gz
$ cd dist/greet-x86_64-linux/lib/ruby/gems/*/ && ls -d gems/bigdecimal-* gems/base64-* gems/kdl-* bundler/gems/Fledge-*
bundler/gems/Fledge-e1e052e8f831
gems/base64-0.2.0
gems/base64-0.3.0
gems/bigdecimal-3.1.9
gems/bigdecimal-4.1.3
gems/kdl-2.2.0
```
<!-- SPDX-SnippetEnd -->

To keep all of that out, give Fledge a separate bundle, in a folder inside the project.

1. Make a folder named `build` in the project, and save this as `build/Gemfile`:

   <!-- SPDX-SnippetBegin -->
   <!--
     SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
     SPDX-License-Identifier: MIT-0
   -->
   ```ruby
   source "https://rubygems.org"

   gem "fledge", github: "setdef/Fledge", tag: "v0.28.0"
   ```
   <!-- SPDX-SnippetEnd -->

2. Take the `fledge` line out of the project's `Gemfile`, which leaves:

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

   Then lock the project again, so that `Gemfile.lock` holds only the program's gems. fledge refuses a lockfile the `Gemfile` has moved past.

   <!-- SPDX-SnippetBegin -->
   <!--
     SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
     SPDX-License-Identifier: MIT-0
   -->
   ```console
   $ bundle install
   ```
   <!-- SPDX-SnippetEnd -->

3. In `build`, install Fledge's bundle, and build the project by its path, `..`:

   <!-- SPDX-SnippetBegin -->
   <!--
     SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
     SPDX-License-Identifier: MIT-0
   -->
   ```console
   $ cd build
   $ bundle install
   $ bundle exec fledge build ..
   /home/you/greet/build/dist/greet-x86_64-linux.tar.gz
   ```
   <!-- SPDX-SnippetEnd -->

   fledge builds the project at `..` from that project's `Gemfile`, `Gemfile.lock`, and `.bundle/config`, and Bundler uses the bundle in `build` only to run fledge. The app goes in `build/dist`, which fledge tags with a `CACHEDIR.TAG`, so later builds leave it out.

Nothing compiled this time. The app holds only the runtime's `bigdecimal` and `base64`, and no Fledge or `kdl`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ cd dist/greet-x86_64-linux/lib/ruby/gems/*/ && ls -d gems/bigdecimal-* gems/base64-* gems/kdl-* bundler/gems/Fledge-*
ls: cannot access 'gems/kdl-*': No such file or directory
ls: cannot access 'bundler/gems/Fledge-*': No such file or directory
gems/base64-0.3.0
gems/bigdecimal-4.1.3
```
<!-- SPDX-SnippetEnd -->

The `build` folder is part of the project, so its `Gemfile` and `Gemfile.lock` ship in the app's copy, as `app/build`. To ship neither file, put the folder beside the project instead of in it, and build the project by that path, such as `bundle exec fledge build ../greet`.

> **Why not put Fledge in a development group?** A group keeps neither cost away. Left in, the group ships, as every group does. Left out with `bundle config set --local without development`, the bundle no longer has Fledge, and `bundle exec fledge build` stops with Bundler's `fledge is not currently included in the bundle`. Either way, Bundler resolves every group of a `Gemfile` together, so Bundler still locks the program's `bigdecimal` at 3.1, as `kdl` requires.
>
> <!-- SPDX-SnippetBegin -->
> <!--
>   SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
>   SPDX-License-Identifier: MIT-0
> -->
> ```ruby
> # Wrong: Bundler still locks bigdecimal 3.1 for the program, for kdl.
> group :development do
>   gem "fledge", github: "setdef/Fledge", tag: "v0.28.0"
> end
> ```
> <!-- SPDX-SnippetEnd -->

## What you can't leave out

Every app holds the whole runtime for its platform: Ruby, its standard library, and the default and bundled gems it comes with. fledge has no way to leave any of them out. A gem in your `Gemfile.lock` that the runtime has at the same version ships once, as the runtime's.
