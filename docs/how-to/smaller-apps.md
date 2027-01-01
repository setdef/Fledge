# Make your app smaller

An app that `fledge build` writes holds three things: the runtime, a copy of the project, and the project's gems. This guide covers each way to keep the copy and the gems to what your program needs, and what each way costs. You can't leave out a part of Ruby, as [What you can't leave out](#what-you-cant-leave-out) says.

The examples carry on with the `greet` project from [the tutorial](../tutorial.md): a `main.rb` that prints a green greeting with Rainbow, a `Gemfile` with `rainbow` in it, and a `fledge.kdl` with `name "greet"` in it. The commands and output are from x86-64 Linux.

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
$ fledge build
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
$ fledge build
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

## Leave gems out

fledge ships the gems of your `Gemfile`'s default group alone ([Which gems ship](gem-sources.md#which-gems-ship)). Put each tool your program never requires, such as a test framework or a linter, in a group:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
group :development, :test do
  gem "rake"
  gem "minitest"
end
```
<!-- SPDX-SnippetEnd -->

To leave out a group that Bundler's `with` setting lists, take it out of that setting. To leave one out of a single build, set `BUNDLE_WITHOUT` for that command:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ BUNDLE_WITHOUT=tools fledge build
```
<!-- SPDX-SnippetEnd -->

## What you can't leave out

Every app has Ruby, its standard library, and the default and bundled gems it comes with. fledge has no way to leave any of them out. A gem in your `Gemfile.lock` that the runtime has at the same version ships once, as the runtime's.

fledge already leaves out what an app doesn't run: the [`.gem` file of each gem](../reference/differences.md#the-gems-gem-files), and the headers and static libraries that only compiling gems needs. [`build-tools`](../reference/fledge-kdl.md#build-tools) puts the `.gem` files in, with Fledge, so set it only for an app that makes others.
