# What a built app holds, and how it starts

This page describes the app `fledge build` writes: its files, the `fledge.cfg` its launcher reads, what the launcher does before your program runs, and the exit statuses a person can meet. It's for checking a build, supporting the people who run your app, and knowing what they receive.

## Files

`fledge build` writes, in `dist` (or the folder you give `--out`):

| File | What it is |
| - | - |
| `NAME-PLATFORM/` | the app folder |
| `NAME-PLATFORM.tar.gz`, or `.zip` on Windows | the app folder, packed |
| `NAME-PLATFORM.dmg`, `-setup.exe`, `.AppImage`, `.deb`, `.rpm`, `.msix` | each installer the app gets |
| `NAME-VERSION-PLATFORM.gem` | the gem [`packages`](fledge-kdl.md#packages) asks for |
| `NAME-OS-CPU-VERSION.tgz`, `NAME-VERSION.tgz` | the npm packages `packages` asks for: the platform's and the main one |
| `NAME-VERSION-py3-none-PLATFORM.whl` | the wheel `packages` asks for |
| `install.sh`, `install.ps1` | the scripts [`install-scripts`](fledge-kdl.md#install-scripts) asks for |
| each of those `.sha256` | the file's SHA-256 and name, as `sha256sum -c` reads them |
| `CACHEDIR.TAG` | marks the folder as build output, so that backups and later builds skip it |

A `.tar.gz` records no owner of yours: each entry belongs to user and group 0.

The build prints the absolute path of each archive, installer, package, and install script on standard output, one per line. It doesn't print the `.sha256` files.

A build replaces the app, archive, installers, packages, and install scripts that an earlier build of the same name wrote in the folder. It writes `CACHEDIR.TAG` when it made the folder or found it empty, so a folder that already held something gets none. fledge refuses the project's folder as the output folder.

## Which program and project a build takes

The `PATH` you give `fledge build`, the current folder by default, is a program's file or a project's folder. The project is the nearest folder at or above `PATH` that holds a `Gemfile`, a `gems.rb`, a `fledge.kdl`, or a gemspec, without passing a folder that holds `.git`. Where there is none, it is `PATH` itself when `PATH` is a folder, or else the folder that holds the file. fledge refuses a project at your home folder, since the app would hold everything in it.

For a file, the app runs that program. When `fledge.kdl` has [`program`](fledge-kdl.md#program) nodes, the file must be one of them, and the app holds that program alone. For a folder, fledge takes the first of these that the project has:

1. every program its `fledge.kdl` lists;
2. the executable its gemspec lists, when the gemspec lists exactly one and the file exists;
3. the folder's `main.rb`.

A folder with none of them fails the build.

## The app folder

On Linux, for an app named `greet`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```
greet-x86_64-linux/
├── greet          the launcher, the program a person runs
├── fledge.cfg     what the launcher runs
├── app/           the project's files, with its Gemfile and .bundle/config
├── bin/           Ruby, and the gems' executables
├── include/       Ruby's headers
├── lib/           Ruby's library, its standard library, and the gems
├── libexec/
└── notices/       the license and notice of everything in the runtime
```
<!-- SPDX-SnippetEnd -->

- **Windows** has `greet.exe` as the launcher, and Ruby in a `ruby` folder. A windowed program's launcher is a Windows GUI program, so it opens no console window.
- **macOS**, for a windowed app, holds `NAME.app`, a bundle whose `Contents/MacOS/NAME` is the launcher, and whose `Contents/Resources` holds `fledge.cfg`, `app`, and the runtime. An app built with a [provisioning profile](../how-to/signing.md#macos-give-the-app-a-provisioning-profile) has it as `Contents/embedded.provisionprofile`. A console app's folder is laid out as on Linux.
- **Linux**, for a windowed app, adds `IDENTIFIER.desktop`, its icons under `share/icons/hicolor`, and the definitions of the file types it defines under `share/mime/packages`.
- **Several programs** put one launcher in the folder for each program, beside the same `app` and runtime.
- **[`build-tools`](fledge-kdl.md#build-tools)** adds a `tools` folder: Fledge, in `tools/fledge`, with which the app builds other apps, and a list of where the app has each gem that was compiled for it.

The app holds Ruby's headers so that a program can compile with `mkmf` where the computer has a compiler, as it can under `ruby`. fledge leaves out the rest of what the runtime holds for compiling gems.

An app has each gem once, unpacked. It doesn't have the `.gem` file that the gem came in, which RubyGems keeps in the `cache` folder beside the gems, whether the gem is yours or came with Ruby. [The gems' `.gem` files](differences.md#the-gems-gem-files) says what that changes for a program, and what to do if yours needs one. Two kinds of app have such files:

- An app with [`build-tools`](fledge-kdl.md#build-tools) has all of them ([The `.gem` files of an app that builds others](#the-gem-files-of-an-app-that-builds-others)).
- A Windows app has one in `notices`, the source of `win32ole`, part of which Ruby has under the Artistic License. Outfit puts it there for that license.

### The `.gem` files of an app that builds others

An app with [`build-tools`](fledge-kdl.md#build-tools) has the `.gem` file of each of its gems, in the `cache` folder beside the gems, and gives them to the apps that it builds. Each of your gems' files is the published one, except in a Mac app that you build with `--sign`. Apple looks inside these files, and refuses an app for compiled code there that the app's developer didn't sign, so fledge signs that code. A `.gem` file that has compiled code, as those of `nokogiri` and `sqlite3` can, then differs from the published one:

- **Each compiled program and library** has your signature in place of the author's.
- **A bundle** in the gem, such as a `.app`, also gets `_CodeSignature/CodeResources`, where macOS keeps the rest of a bundle's signature.
- **The checksums** in the file fit its new contents, so RubyGems accepts it.
- **A signature that the author made with `gem cert`** is left out, since it says that the file is as the author made it. The build says which gems' files lost one.

Everything else is as the author packed it: the other files, and the gem's metadata. The app finds its gems, their versions, and their files as it does without `--sign`. The difference matters to:

- **Somebody who checks a file's SHA-256.** It isn't the one that the gem server gives, and it changes with each build, since a signature has the time in it. The published SHA-256 is in the app's `app/Gemfile.lock`.
- **Somebody who wants the gem itself.** Get it from its gem server, and don't publish the file from the app: it's the author's gem with your signature on its code.
- **Somebody who runs `gem pristine` in the app.** It puts back code that you signed. It compiles a gem that has an extension again, with that Mac's compiler, and you didn't sign what that makes.
- **Somebody who runs Bundler on a project with these files.** Where `Gemfile.lock` has the published SHA-256, Bundler stops with `Bundler found mismatched checksums`. The Fledge in the app [takes the file all the same](fledge-kdl.md#what-a-build-takes-from-the-app).

The files of Ruby's gems come with Outfit's ruby. Some, such as those of `rdoc` and `nkf`, aren't the files that RubyGems.org has for the same versions, whether or not the app is signed.

### The project's files

`app` holds a copy of the project's folder as it is when you build, with changes you haven't committed. fledge leaves out:

- what git ignores there. Git reads the `.gitignore` in each folder, the repository's `.git/info/exclude`, and your excludes file (`core.excludesFile`), and never ignores a file it tracks;
- the `.git` of the project and of every repository inside it;
- Bundler's folders at the project's top: `.bundle`, `vendor/bundle`, and `vendor/cache`, since the app's gems come from `Gemfile.lock`;
- `vendor/fledge` at the project's top, where [`fledge vendor`](../how-to/compile-once-on-a-mac.md) keeps compiled gems;
- the folder the build writes to;
- every folder that holds a [`CACHEDIR.TAG`](https://bford.info/cachedir/), as each folder a build wrote to does;
- in a phone's app, the project's [`host`](fledge-kdl.md#ios) folder.

These ship though git ignores them:

- the files and folders that [`ship-ignored`](fledge-kdl.md#ship-ignored) lists in `fledge.kdl`;
- each program, the `Gemfile`, and its lockfile, which many projects ignore;
- for a gem inside the project, what fledge compiled of it, and the libraries in its folder that its compiled files load.

A compiled file of the project's that no gem holds, such as a `.dylib` your program opens with Fiddle, ships as you have it. fledge doesn't read what it needs, since a program may open such a file only on a computer that can load it, so you answer for it: in a Mac app, for the macOS it runs on. A gem inside the project is a gem, and its compiled files are checked as any gem's are.

A build says on standard error what it left out because git ignores it, and what it shipped, unasked, because the app can't run without it. It prints nothing about them when there are none. It lists a folder by its name alone, the files nearest the project's top first, and after ten names only how many more there are; `git status --ignored` lists them all.

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```
Shipping Gemfile.lock, which git ignores, because the app can't run without it
Leaving out what git ignores: .env, log/, and tmp/. If the app needs one, name it in fledge.kdl, as in ship-ignored "public/assets"
```
<!-- SPDX-SnippetEnd -->

Where the rules come from depends on the project's folder:

| The project is | fledge leaves out |
| - | - |
| in a git repository | what that repository's rules ignore |
| in a repository, with another inside it, such as a submodule | in each, what its rules ignore |
| in no repository, as a copy in a container may be, or in a folder its repository ignores | what the project's `.gitignore` files list |
| in no repository, with no `.gitignore` outside `.git`, Bundler's folders, `vendor/fledge`, the folder the build writes to, and folders with a `CACHEDIR.TAG` | nothing on git's account, and the build needs no git |

When git is needed and isn't on `PATH`, or refuses to answer, the build fails and says why: an app with your `.env` in it would be worse than none. Git refuses, for example, a repository that another user owns, which a container that mounts a checkout often has, and says which `git config` command allows it. On a computer with no git, build a copy of the project's folder that holds no `.git` and no `.gitignore`, which ships whole.

> [!WARNING]
> Git doesn't ignore a file only because you never added it. An untracked file that no rule matches ships. `git status` lists those, and `git ls-files --others --exclude-standard` prints their paths alone.

## fledge.cfg

The launcher reads `fledge.cfg` beside it to learn what to run. fledge writes it; you never need to edit it, and a launcher refuses one that is damaged.

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```
# Written by fledge build 0.37.12 for x86_64-linux: what this app's program runs.
# Main program: greet
# Needs glibc 2.28 or newer, the newest any of its compiled files needs.
entry = main.rb
gemfile = Gemfile
```
<!-- SPDX-SnippetEnd -->

The comment lines say which Fledge wrote it, for which platform, the app's main program, on Linux the oldest glibc the app runs on. Each other line is `key = value`:

| Key | Value |
| - | - |
| `entry` | the program's file, in `app` |
| `gemfile` | the project's `Gemfile`, in `app`, when it has one |
| `bundler` | the Bundler version the app runs with, when the lockfile lists one other than the runtime's |
| `identifier` | the program's `identifier` |
| `system_libraries` | the Linux libraries the app checks for at start, separated by spaces |
| `system_typelibs` | the GObject introspection typelibs the app checks for at start |
| `visual_c_runtime` | the Visual C++ runtime DLLs a `central` app checks for at start |
| `macos_minimum` | the oldest macOS the app runs on, when `fledge.kdl`'s [`minimum-version`](fledge-kdl.md#macos) is newer than Fledge's runtime's |
| `ruby` | `../..`, in `tools/fledge/fledge.cfg` alone: that program runs on the Ruby of the app it is in |

An app of several programs gives each program a section, `[NAME]`, with its `entry` and `identifier`; the launcher reads the section named for its own file name, ignoring case.

## What the launcher does

When a person runs the app, the launcher:

1. finds the folder it is in, through any links;
2. reads `fledge.cfg`;
3. on Linux, checks that the computer has each `system_libraries` library and `system_typelibs` typelib, by loading it;
4. on macOS, checks that the Mac's version is no older than `macos_minimum`;
5. on Windows, checks for each `visual_c_runtime` DLL in System32, gives the process the app's identifier as its AppUserModelID, so that the taskbar groups it with its shortcut, and limits where Windows looks for DLLs to the app's Ruby and the system;
6. on macOS, for an app that opens files, collects the paths of the files Finder opened it with;
7. sets aside every environment variable that would change Ruby, RubyGems, or Bundler: those whose names start with `RUBY`, `GEM_`, `BUNDLE_`, or `BUNDLER_`, `GEMRC`, and `RI_FORCE_PATH_FOR_DLL`;
8. starts Ruby on `app/ENTRY`, with the person's arguments after it, and with `RUBYOPT` off;
9. puts the runtime's `bin` first on `PATH`, so a program that runs `ruby` or a gem's executable gets the app's;
10. when the app has a `Gemfile`, sets up its gems as `bundle exec` does, from the app's `Gemfile`, lockfile, and `.bundle/config`, frozen;
11. gives the variables it set aside back to the program's `ENV`, as `bundle exec` leaves a program's environment, so that the program's child processes see the person's Ruby settings, and the app's gems never did.

Then your program runs, as `ruby main.rb` would run it. Ctrl-C and a hangup end the app as they end `ruby`, and the app's exit status is your program's.

### Ruby run from inside the app

A program that starts `ruby` (`RbConfig.ruby`) on one of the app's programs, such as to restart itself, gets that program's launcher, with its gems set up again. `ruby` run on any other script, or with an option before the script, runs as plain Ruby.

## Exit statuses

Beside your program's statuses, a person can meet these, each with a message on standard error that starts with the program's name:

| Status | Meaning | What to tell them |
| - | - | - |
| 66 | The app is incomplete: `fledge.cfg` or the program's file is missing, `fledge.cfg` has no section for a program of the launcher's name, or `tools/fledge/fledge` isn't in its app's `tools` folder. | Unpack the archive again, whole. |
| 70 | The app could not start: `fledge.cfg` is damaged, a file of Ruby's is missing, or Ruby, RubyGems, or Bundler failed to start. | Read the message; unpack the archive again into a new folder. |
| 72 | The computer lacks something the app needs from its system: a Linux library or typelib, Microsoft's Visual C++ Redistributable, or a new enough macOS. | Install what the message says, from the distribution's packages or Microsoft's link in the message, or update macOS. |

The command of a gem, an npm package, or a wheel can also [exit with 126 or 127](fledge-kdl.md#when-a-command-cant-start-the-app), before the app starts.

## Notices

The `notices` folder holds the licenses and notices of everything in the runtime: Ruby, its libraries, Fledge's launcher, and the tools it carries. Its notices list the runtime alone; your app's code and gems are yours to license, and to give notices for. `NOTICES.txt` gives the address of the release that the app's ruby came from.

An app on the opt-in runtime also holds, in `notices`, the source of each component Outfit rules "opt-in only", with a `BUILD.txt` that says how it was built. [The licensing page](licensing.md#components-that-only-an-opt-in-runtime-contains) lists each one's folder. Fledge's and Outfit's releases publish the same source. Fledge's release also publishes each runtime's software bill of materials, as SPDX.

An app has two bills of materials, and each describes what its author released, not the app:

| File | What it lists |
| - | - |
| `notices/sbom.spdx.json` | each file that Fledge added to the ruby for the runtime |
| `notices/outfit/sbom.spdx.json` | each file of the ruby, as Outfit released it |

When you compare them with the app's files, expect these differences:

- They list files that the app doesn't have: the [`.gem` files](differences.md#the-gems-gem-files) of Ruby's gems, what the runtime holds for compiling gems, such as static libraries, and what only a build uses, such as the runtime's `tools` folder.
- Fledge's lists the launcher as `launcher`, and an app has it under the name of each of its programs.
- Outfit's lists its own `bin/ruby`, which Fledge replaces.
- In an app that you sign, compiled files have another SHA-256.
- Neither lists your project or its gems.

`fledge build` doesn't edit either for what it leaves out. So Outfit's is the file that its release has, and Fledge's is too, unless your project [chose another ruby](fledge-kdl.md#ruby), which Fledge's then refers to.
