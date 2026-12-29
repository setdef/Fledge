# fledge.kdl

`fledge.kdl` describes how an app presents itself to the person who runs it: its name, version, build number, icon, identifier, installers, packages, the files it opens, what each system needs to know about its libraries, which of the files git ignores it ships, which release its ruby comes from, and the choices it makes that add to what you owe. It is optional, and so is every node in it. A project with no `fledge.kdl` builds as a console app named for its gemspec or its folder.

This page is the complete list of nodes. For a walk through the common ones, see the [tutorial](../tutorial.md) and [Make a windowed app](../how-to/windowed-app.md).

## The file

- **Where it goes:** the project's root folder, beside the `Gemfile`. A `fledge.kdl` also marks a folder as a project's root when the folder has no `Gemfile` or gemspec.
- **Format:** [KDL 2](https://kdl.dev). Each line is a node: a name, then its values. A value is a string in double quotes (`"Cool App"`), a bare word where KDL allows one (`windowed`), or `#true` or `#false`. A property is written `key=value` after the node's name. Children go in braces.
- **Strictness:** fledge refuses a node or property it does not know, a value of the wrong type, and a node given twice where it takes one value, and names the node and what it expected: the nodes whose braces hold it, then the node, as in `fledge.kdl: windows: visual-c-runtime must be local ... or central`. Where a name comes more than once, as `program`, `file-association`, and `dependency` do, the message adds the node's first value: `fledge.kdl: program "bin/cli" takes no property paht=`. A node of these with no value is "a `program` node with no entry". A typo fails the build instead of being ignored.
- **Lists:** a node that takes several values takes them all on one line (`installers dmg nsis`). Writing the node again adds its values to the list.
- **Schema:** [`fledge-kdl.schema.kdl`](fledge-kdl.schema.kdl) gives the shape of each node in [KDL Schema 1.0.0](https://github.com/kdl-org/kdl/blob/main/SCHEMA-SPEC.md), for a tool that checks a `fledge.kdl`: the nodes each level holds, how many of each, and the values and properties each takes. Its header says how to read what KDL Schema leaves open. fledge refuses everything the schema refuses, and also breaks of the rules between nodes that this page gives and a schema can't state, such as `installers dmg` for a console app, and a `program` or a `ship-ignored` path that the project lacks.
- **A `fledge.yml`:** the YAML file of the same settings that Fledge 0.17.0 and earlier read. fledge refuses a project whose root holds one, so that its settings are not quietly ignored: write each key as the node of its name on this page, with hyphens for underscores, and delete the file.

The examples on this page describe one app, Cool App, a notes app made by Example, Inc.

## Identity

| Node | Value | Default | Used for |
| - | - | - | - |
| `name` | text | the gemspec's name, or the project folder's name, camelized (`cool-app` becomes `CoolApp`) | the program's file name, the app folder's name, and what every system shows |
| `version` | a quoted version that begins with a number, such as `"1.2.3"` | the gemspec's version, or `"0.0.0"` | every system's version fields (see [How each system reads the version](#how-each-system-reads-the-version)) |
| `build` | one to three whole numbers between periods, quoted, such as `"417"` or `"1.2.417"` | the version's first three numbers | the build number a store or an updater compares, to tell one build of a version from the next (see [How each system reads the build](#how-each-system-reads-the-build)) |
| `kind` | `console` or `windowed` | `console` | whether the program runs in a terminal or opens windows |
| `identifier` | reverse-DNS, such as `"com.example.CoolApp"` | none | the name each system identifies the app by; a windowed app and a phone's app need one |
| `icon` | the icon files' path without an extension, from the project's root, such as `"icons/app"` | none, so each system shows its default icon | see [Icon files](#icon-files) |
| `publisher` | text | the gemspec's authors, joined with commas | Windows' company name, the setup program's publisher, a `.deb`'s maintainer, an `.rpm`'s vendor, an MSIX package's publisher name; a [console app's `.deb` or `.rpm`](#a-deb-of-a-console-app) needs it |
| `copyright` | text, such as `"© 2026 Example, Inc."` | none | macOS's copyright line, Windows' copyright, the setup program's branding |
| `description` | one line, such as `"Keeps your notes"` | the gemspec's `summary`, on one line | a Linux desktop entry's comment, a `.deb`'s synopsis, an `.rpm`'s summary, Windows' comments, an MSIX package's description, a gem's summary |
| `long-description` | text in paragraphs | none | a `.deb`'s extended description, an `.rpm`'s and a gem's description |
| `homepage` | an `http` or `https` URL | the gemspec's `homepage`, when it is such a URL | a `.deb`'s homepage, an `.rpm`'s URL, the links of the setup program's entry in Windows' installed apps, and a gem's homepage |
| `license` | an [SPDX license expression](https://spdx.org/licenses/), such as `"MIT"` or `"MIT OR Apache-2.0"` | the gemspec's `licenses`, joined with `OR` | a gem's licenses, an `.rpm`'s, and the `License` of a [console app's `.deb`](#a-deb-of-a-console-app) |
| `license-file` | a UTF-8 file in the project, such as `"LICENSE.txt"` | none | a page the setup program shows before it installs, a `.deb`'s `/usr/share/doc/PACKAGE/copyright`, and an `.rpm`'s `/usr/share/licenses/PACKAGE/LICENSE` |

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
name "Cool App"
version "1.2.3"
build "1.2.417"
kind windowed
identifier "com.example.CoolApp"
icon "icons/app"
publisher "Example, Inc."
copyright "© 2026 Example, Inc."
description "Keeps your notes"
long-description """
    Cool App keeps your notes in plain text files,
    one file to a note.
    """
homepage "https://example.com/cool-app"
license "MIT"
license-file "LICENSE.txt"
```
<!-- SPDX-SnippetEnd -->

The gemspec is the one in the project's root folder, when there is exactly one. fledge skips a `summary` that begins with `TODO` or `FIXME`, as `bundle gem` writes it.

### Rules for each value

- **`name`**, and a program's `name=`, may hold spaces. fledge refuses an empty name, a name with `/ \ : * ? " < > |` or a control character, and one that ends in a period or a space. It refuses the device names Windows reserves, in any case and with or without an extension: `con`, `prn`, `aux`, `nul`, and `com` or `lpt` followed by one digit, `com0` to `com9` and `lpt0` to `lpt9`, so `COM0.txt` fails too. On macOS and Linux, where a program's file has no extension, it also refuses `app`, `fledge.cfg`, and, with `build-tools`, `tools`, in any case, since the app folder holds files of those names. On every system it refuses a name that matches a file of the runtime's.
- **`version`** must be a version RubyGems reads, beginning with a number: `"1.2"`, `"1.2.3"`, and `"2.0.0-beta.1"` all are. Write it in quotes: a KDL parser reads `1.10` as the number 1.1, and fledge refuses a number.
- **`build`** is one to three whole numbers between periods, as Apple's `CFBundleVersion` is. Write it in quotes, as `version`: a KDL parser reads `1.10` as the number 1.1, and fledge refuses a number. fledge refuses the older `macos { build }` and the `macos` node with it, and gives the `build` line to write.
- **`identifier`** is two or more parts between dots, each of letters, digits, and hyphens, at most 128 characters in all. Use a domain you control, reversed. Android takes stricter identifiers: see [android](#android).
- **`description`** is one line; put the rest in `long-description`.
- **`license`** is an SPDX license expression: license identifiers, each with `+` or `WITH` an exception if it has one, joined by `AND` and `OR`, with parentheses. fledge refuses text that isn't of that form, and a build warns about an identifier that RubyGems' copy of SPDX's list doesn't have, with the identifier RubyGems suggests. Text such as `"Apache 2.0"` is refused; write `"Apache-2.0"`. `license` names the license, and [`license-file`](#identity) is its text.
- **`license-file`** is a file in the project, with `/` between folders. It may not leave the project (`..`) or name a folder.

> [!WARNING]
> A windowed app with no `identifier` fails to build, and so does a phone's app. fledge's message suggests one, made from the gemspec's GitHub homepage (`io.github.OWNER.App`) when there is one, or else `com.example.App`. The suggestion is one every system takes: it turns each accented letter of the owner and of the app's name into its plain letter and then keeps only the ASCII letters and digits, so `my-org` gives `io.github.myorg` and `Café` gives `Cafe`, and it falls back to `com.example` for an owner that has none or starts with a digit. Don't ship the `com.example` one: each system uses the identifier to tell your app from others, and it should not change once people have installed the app.

### How each system reads the version

Each system takes the numbers it can hold from `version`, so one `version` serves them all:

| System | Reads `"2.10.3-beta.1"` as |
| - | - |
| macOS | `2.10.3` (`CFBundleShortVersionString`, and `CFBundleVersion` unless [`build`](#how-each-system-reads-the-build) is given) |
| Windows | `2.10.3.0` (each part at most 65535) |
| MSIX | `2.10.3.0` |
| `.deb` and `.rpm` | `2.10.3~beta.1`, so a prerelease sorts before its release |
| Android | `versionName` `2.10.3-beta.1`, and `versionCode` `2010003`, unless [`build`](#how-each-system-reads-the-build) is given: the major version times 1,000,000, plus the minor times 1,000, plus the patch |
| iOS | `2.10.3` (`MARKETING_VERSION`, and `CURRENT_PROJECT_VERSION` unless [`build`](#how-each-system-reads-the-build) is given) |

Without `build`, for Android's `versionCode`, the minor and the patch may be at most 999, and the code at most 2,100,000,000; fledge refuses a version that does not fit.

### How each system reads the build

`build` is the number a store or an updater compares to tell one build of a version from the next, so that you can upload a version a second time without changing what a person sees as `version`. Without it, each system makes its number from `version`.

| System | What `build` is |
| - | - |
| macOS | the bundle's `CFBundleVersion`. `CFBundleShortVersionString` stays `version`'s numbers. |
| iOS | the Xcode project's `CURRENT_PROJECT_VERSION`, which Xcode writes into the app's `Info.plist` as `CFBundleVersion`. `MARKETING_VERSION`, which becomes `CFBundleShortVersionString`, stays `version`'s numbers. |
| Android | the `versionCode`. A build of one number is the code as it is. A build of two or three numbers makes the code as a version does: the major times 1,000,000, plus the minor times 1,000, plus the patch, so `"1.2.417"` is `1002417`. fledge refuses a build whose code Android can't take, and says why: a code is from 1 to 2,100,000,000, and the minor and the patch are at most 999. `versionName` stays `version`. |
| Windows, Linux | ignored |

> [!WARNING]
> Android refuses an update whose `versionCode` is lower than the installed one's, and Google Play takes no code it has taken for another version. A project that has shipped on Android without `build` has codes made from its versions, so its first `build` must give a greater code: after version `1.2.3`, whose code is `1002003`, `build "417"` gives `417`, and phones refuse the update. Going from a build with periods to a build of one number does the same, since `"1.2.417"` is `1002417` and `"417"` is `417`.

### Icon files

`icon` is the files' path without their extension, with `/` between folders. It may not leave the project (`..`) or start at a file system's root (`/`); fledge refuses it, naming the node and the path. fledge takes, from `icons/app`:

| System | Files | Notes |
| - | - | - |
| macOS | `icons/app.icns` | make it from PNGs with `iconutil -c icns` |
| Windows | `icons/app.ico` | holding the sizes Windows shows, 16 to 256 pixels |
| Linux | `icons/app-16.png`, `-32`, `-64`, `-128`, `-256`, `-512` | at least one; fledge warns about each size missing, and desktops scale the nearest one |
| MSIX | `icons/app-44.png`, `-50`, `-150` | all three |
| iOS | `icons/app-1024.png` | Xcode makes the other sizes from it |
| Android | `icons/app-48.png`, `-72`, `-96`, `-144`, `-192` | all five, one for each screen density |

A build fails when a file its system needs is missing, and fledge names the file. A build reads only the files for its system, so you can add each system's icon when you start building for that system. With no `icon`, each system shows its default icon, and an iOS app's project has no asset catalog.

## links

The addresses a package's page links to besides `homepage`.

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
links {
    source "https://github.com/example/cool-app"
    changelog "https://example.com/cool-app/changes"
    issues "https://example.com/cool-app/issues"
}
```
<!-- SPDX-SnippetEnd -->

| Node | Value | Default: the gemspec's metadata | On a gem's page |
| - | - | - | - |
| `source` | an `http` or `https` URL | `source_code_uri` | Source Code |
| `changelog` | an `http` or `https` URL | `changelog_uri` | Changelog |
| `issues` | an `http` or `https` URL | `bug_tracker_uri` | Bug Tracker |

## packages

The package managers fledge writes a package for, beside the archive, each by the name the app has in that package manager's registry. fledge writes a package only for a project that asks for one here, and never publishes it: you publish each with the package manager's tool. A build writes the packages of the platform it builds for: this computer's, or the one that [`--target`](platforms.md#build-for-another-platform) gives. For a macOS or Linux app, a Windows computer can't write them. [Publish your app to package registries](../how-to/packages.md) walks through it.

Of these packages, only a wheel can keep an app with a `minimum-version` off an older Mac ([`macos`](#macos)).

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
packages {
    rubygems "cool-app"
    npm "cool-app" {
        platforms arm64-darwin x86_64-linux x64-mingw-ucrt
    }
    pypi "cool-app"
}
```
<!-- SPDX-SnippetEnd -->

| Node | Value | File a build writes | Publish with |
| - | - | - | - |
| `rubygems` | the gem's name: letters, digits, periods, hyphens, and underscores, with at least one letter and no punctuation first | `NAME-VERSION-PLATFORM.gem` and `NAME-VERSION.gem` | `gem push` |
| `npm` | the main package's name on npm, with a scope such as `@example/` or without one: lower-case letters, digits, periods, hyphens, and underscores, with a letter or digit first. Holds `platforms` in braces. | `NAME-OS-CPU-VERSION.tgz` and `NAME-VERSION.tgz` | `npm publish` |
| `pypi` | the name on PyPI: letters, digits, periods, hyphens, and underscores, with a letter or digit first and last | `NAME-VERSION-py3-none-PLATFORM.whl` | `uv publish` |

Each package has a `.sha256` beside it, as the archive has.

### When a command can't start the app

A command that any of the three packages installs exits with its program's status. When it can't start the program, it says why and what to do on standard error, and exits with one of the statuses that [`env`](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/env.html) gives them:

| Status | Meaning |
| - | - |
| 127 | The app isn't there: its program's file is missing, or, for npm, the platform's package isn't installed or there is none for the platform. |
| 126 | The app is there and can't be started, such as a program that may not run, or, on Linux, one built for the other C library. An npm package's command on some versions of Node aborts instead for that last one, as the paragraph after this table says. |

So that a script can tell these from your program's statuses, don't have your program exit with 126 or 127. A damaged program file is an exception: on some systems, the command ends with the shell's or Node's message and status. An npm package's command is another: on Node 22 from 22.15, and on Node 23.11 to 26.0, when the system refuses a program whose file has its bytes and may run, such as one built for the other C library, Node prints a stack trace, and the status is 134.

### The gem

`gem install` puts the app folder in the gem's folder, under `libexec`, and installs a command for each program. The command is a Ruby script that starts the program with the words it was given, and exits with its status.

- **One gem for each platform** that you build the app for. The platform in the file's name is the one [`fledge build`](platforms.md) uses, with `-gnu` after it on Linux with glibc, such as `cool-app-1.2.3-x86_64-linux-gnu.gem`, since RubyGems would take a plain `x86_64-linux` gem on musl too.
- **One gem for the platform `ruby`,** such as `cool-app-1.2.3.gem`, for the computers that the app has no build for. It has no app and no command in it. `gem install` and `bundle install` stop when they get it, and say which platform the computer is, and how to list the platforms that the app has builds for ([what a person sees](../how-to/packages.md#on-a-platform-without-a-build)). It asks nothing of the network. With it, a project can lock the platform `ruby`, or one that the app has no build for, with your gem in its `Gemfile`. It is the same bytes whichever platform's build writes it, when the builds share a fledge version, `fledge.kdl`, gemspec, and `SOURCE_DATE_EPOCH`. Push it once, after every platform's gem.
- **A computer that the app has a build for** gets the gem for `ruby` in two cases, and `bundle install` then stops. When `Gemfile.lock` lists `ruby` and other computers' platforms but not this one's, run `bundle lock --add-platform` with this one's, such as `bundle lock --add-platform x86_64-linux-gnu`. When Bundler's setting `force_ruby_platform` is on, run `bundle config unset force_ruby_platform`.
- **On Linux with glibc,** a project with the gem in its `Gemfile` needs RubyGems 3.3.21 or later on every computer that runs Bundler in it: an older one reads `x86_64-linux-gnu` in `Gemfile.lock` as `x86_64-linux`, and can write it back so. `gem install` works with RubyGems 3.2.3 or later. No older RubyGems installs the musl gem. [With an older RubyGems on Linux](../how-to/packages.md#with-an-older-rubygems-on-linux) says what a person reads, and how to update RubyGems and repair `Gemfile.lock`.
- **A gem for musl requires RubyGems 3.3.21 or later,** the first that tells a musl system from a glibc one. The glibc gem requires no particular RubyGems, so the one that Ubuntu 22.04, Debian 12, or AlmaLinux 9 comes with installs it. Alpine 3.20, the oldest Alpine that a Fledge app runs on, comes with RubyGems 3.5.22. On musl, an older RubyGems doesn't install your musl gem. It installs the glibc gem, whose command can't start the app, or an earlier version's musl gem that has no such requirement, and `bundle install` can stop with a message that names RubyGems 3.3.21, or with the one of the gem for `ruby`. The person runs `gem update --system 3.3.21`, and then `gem install cool-app` again.
- **The version** is `version` as RubyGems writes it: `2.0.0-beta.1` is `2.0.0.pre.beta.1`, which `gem install` takes only with `--pre`.
- **The command** of an app of one program is the first of these that the project has: the program's `name` in `fledge.kdl`; the file name of the gemspec's executable, when that executable is the program; or the gem's name. So `name "greet"` with `rubygems "greet-cli"` installs `greet`, and a gemspec whose executable is `exe/rg` installs `rg`. Each program of an app of several has its own name as its command.
- **Empty folders** of the app folder are not in a gem, which holds files and links.

fledge refuses, before it compiles anything, what RubyGems can't take, and says what to write:

- an app with a windowed program, which [`installers`](#installers) are for
- a project with no description, or no publisher (the gem's author)
- a command that isn't one word on every system, such as `Kitchen Timer`: letters, digits, `.`, `_`, `-`, and `+`, with no punctuation first
- what RubyGems' own checks refuse, such as a link whose host has no period

### The npm packages

`npm install`, `npx`, pnpm, and Yarn install the main package, which installs the package of the platform they run on and holds a command for each program. A person needs Node, and no Ruby.

`platforms` lists every platform you publish, by the names [`fledge build`](platforms.md) uses, such as `platforms arm64-darwin x86_64-linux x64-mingw-ucrt`. List only platforms you do publish: anyone can publish a package of a name you left free.

- **Two files from each build.** The platform's package holds the app, and is named for the main package with the platform after it, such as `cool-app-linux-x64`, so a scope on the main package is on them all:

  | `platforms` | Package name ends in |
  | - | - |
  | `arm64-darwin` | `darwin-arm64` |
  | `x86_64-linux`, `aarch64-linux` | `linux-x64`, `linux-arm64` |
  | `x86_64-linux-musl`, `aarch64-linux-musl` | `linux-x64-musl`, `linux-arm64-musl` |
  | `x64-mingw-ucrt`, `aarch64-mingw-ucrt` | `win32-x64`, `win32-arm64` |

- **The main package** is the same bytes whichever platform's build writes it, when the builds share a fledge version, `fledge.kdl`, gemspec, and `README.md`. Publish it once, after every platform's package.
- **The files' names** are what `npm pack` gives them: `@example/cool-app` at `1.2.3` is `example-cool-app-1.2.3.tgz`.
- **The version** is `version` as npm writes it, with three numbers: `1.2` is `1.2.0`, and `2.0.0.pre.beta.1` is `2.0.0-beta.1`. A version with a fourth number, or with build metadata after `+`, has no form there.
- **The command** is chosen as [the gem's](#the-gem) is, with the package's name, less its scope, in place of the gem's.
- **The page on npm** is the project's `README.md`.
- **What starts the app** is a Node script. On macOS and Linux, a Node with `process.execve` (22.15 and later 22, and 23.11 and later) becomes the app. On Windows, and on an earlier Node, Node waits for the app and returns its status.
- **Symbolic links** are treated as [in a wheel](#the-wheel).
- **A `.gitignore`** in the app is renamed to `.npmignore` by npm as it installs the package, and the build warns of one.

fledge refuses, before it compiles anything, what npm can't take, and says what to write:

- an app with a windowed program, which [`installers`](#installers) are for
- a version with no form on npm
- a `platforms` that lacks the platform of the build
- a package's name longer than 214 characters
- a command that isn't one word on every system
- a `README.md` that isn't UTF-8

### The wheel

`pip install`, `pipx install`, and `uv tool install` put the app folder in the environment they install into, with a command for each program. A person needs no Ruby, only the Python the installer runs on.

- **One wheel for each platform** that you build the app for. The platform tag in the file's name is:

  | The app's platform | Platform tag |
  | - | - |
  | Linux with glibc, x86-64 | `manylinux_2_28_x86_64`, with a newer glibc when a compiled file of the app's needs one |
  | Linux with glibc, ARM64 | `manylinux_2_39_aarch64`, or `manylinux_2_28_aarch64` in a project that [opts in](#opt-in-components), with a newer glibc when a compiled file of the app's needs one |
  | Linux with musl | `musllinux_1_2_x86_64` or `musllinux_1_2_aarch64` |
  | macOS | `macosx_26_0_arm64`, or the major version of the app's [`minimum-version`](#macos), such as `macosx_27_0_arm64` |
  | Windows | `win_amd64` or `win_arm64` |

- **The name** in the file's name is the name on PyPI in lower case, with `_` for each run of periods, hyphens, and underscores: `Cool.App` is `cool_app`.
- **The version** is `version` as PyPI writes it: `2.0.0-beta.1` is `2.0.0b1`, which `pip install` takes only with `--pre`. PyPI's prereleases are `a`, `b`, `rc`, and `dev`, so `alpha` becomes `a`, `beta` becomes `b`, and `pre` and `preview` become `rc`. A version with another word, such as `1.0.0-nightly`, or with build metadata after `+`, has no form there.
- **The command** is chosen as [the gem's](#the-gem) is, with the name on PyPI in place of the gem's.
- **The page on PyPI** is the project's `README.md`, with `description`, `publisher` (the author), `license`, `homepage`, and `links`. PyPI refuses a license that isn't on SPDX's list.
- **On macOS and Linux** the command is a shell script that becomes the app. **On Windows** it is a program pip writes, and Python waits for the app and returns its status.
- **Symbolic links.** A wheel can't hold one, so a link in the project or in a gem becomes a copy of the file or folder it leads to, and each of Ruby's shared libraries is there under one name (see [Symbolic links in a wheel or an npm package](differences.md#symbolic-links-in-a-wheel-or-an-npm-package)). The build refuses a link that leads out of the app, to a folder it is in, or to nothing, and names it.
- **Empty folders** of the app folder are not in a wheel.

fledge refuses, before it compiles anything, what PyPI can't take, and says what to write:

- an app with a windowed program, which [`installers`](#installers) are for
- a version with no form on PyPI
- a command that isn't one word on every system
- a `README.md` that isn't UTF-8

## install-scripts

Asks each build for two scripts that install a console app from its releases on GitHub, `install.sh` for macOS and Linux and `install.ps1` for Windows. You upload them with a release, and a person installs the app with one line. [Let people install your app with one line](../how-to/install-scripts.md) walks through it, and says what the scripts do.

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
links {
    source "https://github.com/example/cool-app"
}
install-scripts {
    platforms arm64-darwin x86_64-linux x64-mingw-ucrt
}
```
<!-- SPDX-SnippetEnd -->

- **`platforms`** lists every platform you publish, by the names [`fledge build`](platforms.md) uses. On a computer of any other, the scripts say that the app has no build for it, and install nothing.
- **The releases** are those of the GitHub repository in [`links { source }`](#links), or in the gemspec's `source_code_uri`. An address of something in the repository, such as `https://github.com/example/cool-app/tree/main`, will do.
- **The files** are `install.sh` and `install.ps1`, beside the archive, each with a `.sha256`. They are the same bytes whichever platform's build writes them, when the builds share a fledge version, `fledge.kdl`, and gemspec. A build of one program of several, such as `fledge build bin/server`, doesn't write them: they install the whole project.
- **The commands** are the ones [a `.deb` or an `.rpm` installs](#a-deb-of-a-console-app): each program's name, or, for an app of one program with no `name`, the gemspec's executable, the name that `packages` gives it, or its program's file name. The scripts install an app of one command under the command's name, and an app of several under the app's `name`, and a new release upgrades it when its commands are others.
- **The oldest system** that the scripts install on is the one that [the app runs on](platforms.md#desktops). A compiled file of a gem's can raise the glibc that one platform's app needs. `install.sh` reads that from the app that it downloads, and stops before it installs one that needs a newer glibc than the computer has.

fledge refuses, before it compiles anything, what the scripts can't install, and says what to write:

- an app with a windowed program, which [`installers`](#installers) are for
- a project whose source isn't in a repository on GitHub, or that doesn't say where it is
- a `platforms` that lacks the platform of the build
- a command that isn't one word on every system, or that is named `ruby`, `gem`, or `bundle`, in any case
- an app or a command whose name has anything but ASCII letters, digits, `.`, `_`, `-`, and `+`, since GitHub changes other characters in the name of a release's file
- `packages` that give an app with no name of its own different names

## installers

The installers an app gets, besides its archive. A windowed app can have any of them; a console app, only [`deb`](#a-deb-of-a-console-app) and [`rpm`](#the-rpm).

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
installers dmg nsis appimage deb rpm
```
<!-- SPDX-SnippetEnd -->

| Value | For an app on | File | What it does |
| - | - | - | - |
| `dmg` | macOS | `NAME-PLATFORM.dmg` | a disk image of the app's bundle beside a link to Applications |
| `nsis` | Windows | `NAME-PLATFORM-setup.exe` | a setup program that installs for the person who runs it, with no administrator, in `%LOCALAPPDATA%\Programs\NAME`, with a Start menu shortcut and an uninstaller |
| `appimage` | Linux, in a project that [opts in](#opt-in-components) | `NAME-PLATFORM.AppImage` | one executable file that holds the app and mounts it with FUSE to start it, for the computers the platform's archive runs on (see [AppImage and FUSE](#appimage-and-fuse)) |
| `deb` | Linux with glibc, x86-64 or ARM64 | `NAME-PLATFORM.deb` | a Debian package, from which `dpkg` installs the app under `/usr/lib/` and the package's name. A windowed app's package is named for the identifier in lower case, such as `com.example.coolapp`, and installs a desktop entry and icons; a [console app's](#a-deb-of-a-console-app) is named for its command, or for the app when it has several, and installs its commands. fledge writes it itself, compressed with gzip, so the same app makes the same bytes on every computer, and each installed file is dated by `SOURCE_DATE_EPOCH`, or October 26, 1985 when that is unset |
| `rpm` | Linux with glibc, x86-64 or ARM64 | `NAME-PLATFORM.rpm` | a package for Fedora, Red Hat Enterprise Linux, and the systems built from them, from which `dnf` installs what the `.deb` installs, under the same name (see [The .rpm](#the-rpm)). fledge writes it itself, compressed with gzip, so the same app makes the same bytes on every computer, and each installed file is dated by `SOURCE_DATE_EPOCH`, or October 26, 1985 when that is unset |
| `msix` | Windows | `NAME-PLATFORM.msix` | an MSIX package, for the Microsoft Store or App Installer. fledge writes it itself, so the same app makes the same bytes on every computer, and each entry is dated by `SOURCE_DATE_EPOCH`, or October 26, 1985 when that is unset |

- **Default for a windowed app:** `dmg nsis`, and `appimage` in a project that chooses [`opt-in-components`](#opt-in-components) in `accept-additional-license-obligations`.
- **Default for a console app:** none.
- **None:** write `installers` with no values.
- The setup program installs silently with `/S`. With a [`license-file`](#identity), it shows the license first, for the person to accept. Its Start menu shortcut carries the `identifier` as its AppUserModelID, which Windows needs before it shows the app's notifications. File times are left out of it, so building the same app again makes the same unsigned setup program, byte for byte, and each installed file is dated when it is installed.
- `apt install ./FILE` installs a `.deb`, and `apt remove` removes it. The package depends on `libc6` at the newest glibc that a file of the app's needs.
- `dnf install ./FILE` installs an `.rpm`, and `dnf remove` removes it.
- An MSIX package holds the app as a full-trust desktop app for Windows 11 and later.
- Each build makes only the installers for the app's system, so one `installers` line serves every platform. [What each installer and signature takes](platforms.md#what-each-installer-and-signature-takes) says which computers can write each. A build that can't write an installer that `installers` lists stops before it starts, and one that can't write a default installer leaves it out and says so.
- A console app can have `deb` and `rpm` alone; fledge refuses `installers` with any other value for one, and names it. A project with a windowed program lists its installers for that program, so `fledge build` of one of its console programs alone writes none, and needs no `description` or `publisher`. The windowed app's `.deb` and `.rpm` don't put its console programs on `PATH`.
- A Linux build refuses `appimage` in a project that hasn't opted in, before it builds anything, and says which line to write. The AppImage runtime links libfuse, under the LGPL-2.1, which only the opt-in runtime contains. A build of a Mac or Windows app ignores `appimage`.
- `msix` needs `windows` to give the package's publisher (see [windows](#windows)).

### A .deb of a console app

After `sudo apt install ./alibi-x86_64-linux.deb`, a person runs `alibi` from their shell. The package holds the app folder in `/usr/lib/` and the package's name, and a link to each program in `/usr/bin`. Nothing else of the app is on `PATH`, so the person's `ruby`, `gem`, and `bundle` stay the ones they had. `apt remove alibi` removes what the package installed.

**Commands.** Each program is a command, named as [the gem's](#the-gem) is. An app of one program with no `name` and no gemspec executable takes the name that `packages` gives it, and npm's less its scope; with no `packages` either, it takes the program's file name, which is the app's, such as `Greet` for a folder `greet`. To choose, write `name "greet"`.

**What `apt show` tells.** The package needs `description` and `publisher`, as a gem does, from `fledge.kdl` or the gemspec, and `apt show` prints them as `Description` and `Maintainer`. It prints `license` and `homepage` as `License` and `Homepage` when the project gives them.

**The package's name** is in lower case, with `-` for each space and `_`:

- An app of one command has the command's name: the command `my_tool` is in the package `my-tool`.
- An app of several commands has the app's [`name`](#identity): `Greeting Tools` is `greeting-tools`. With no `name`, that is the one made from the gemspec or the folder, so the folder `my_tools` gives `mytools`.

An `identifier` doesn't change the package's name. An app of several commands keeps its package's name, so it can reorder, add, rename, and remove commands as long as two or more remain. When an app of one command renames it, the package is renamed too.

A new package name is a new package: people who have the old one remove it first. So rename with care, and set `name` before you add a second command, or the package takes a new name unless the app's name is the first command's.

**The same app.** A newer `version` upgrades the installed package when the two have the same package name, and either:

- the same `publisher`, or
- an [`identifier`](#identity) that a program of each has, compared without case.

Any other package of that name is another app, made with fledge or not. Installing yours over it stops, leaves it as it was, and says whose it is and how to remove it:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```text
greet: not installing: another package named greet is installed, published by Alice, which this app would replace. To install the app, first run: apt remove greet
```
<!-- SPDX-SnippetEnd -->

> [!WARNING]
> When you change the `publisher`, which is the gemspec's authors when `fledge.kdl` gives none, people who have your app read that message, and can't upgrade until they remove it. To spare them, give the app an `identifier`, and publish a version that has it before the version with the new publisher. An `identifier` helps only when the installed package has it too.

To go back to an older version, `apt` asks for `--allow-downgrades`. Without it, `apt` stops before it reads your package's script, so it says nothing of the publisher.

fledge refuses, before it compiles anything, what a package can't take, and says what to write:

- a command that isn't one word, such as `Kitchen Timer`
- a name that can't name a package: one character, a letter outside ASCII, a first character that isn't a letter or digit, or punctuation other than `_`, `+`, `-`, and `.`
- a command named `ruby`, `gem`, or `bundle`, in any case
- `packages` that give an app with no name of its own different names
- a project that lacks a `description` or a `publisher`

**Names that are taken.** `apt` fails to install the package, and says why, on a computer where:

- a command of the app's name is in `/usr/bin`, `/usr/sbin`, `/usr/games`, `/bin`, or `/sbin`, and isn't this app's
- a package of the same name is installed and is [another app](#a-deb-of-a-console-app)

The person removes what has the name, or you rename the app. A command in `/usr/local` doesn't stop the install, and the person's shell goes on finding it first.

> [!WARNING]
> Don't give a command the name of a package that Debian or Ubuntu has, such as `hello`, installed or not. To `apt`, your package and theirs are one: on a computer that takes theirs from its sources, `apt upgrade` replaces your app with theirs when theirs has the greater version, and `apt install hello` answers that your app is installed already.

### The .rpm

An `.rpm` installs with `dnf` on Fedora 44 and later, on Red Hat Enterprise Linux 8, 9, and 10, and on the systems built from them, such as AlmaLinux, where [glibc is new enough for the app](platforms.md#the-oldest-linux-an-app-runs-on). It installs the same files as the app's `.deb`, under the same package name, and a console app has it with the same rules: its [commands, their names, and what fledge refuses](#a-deb-of-a-console-app).

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ sudo dnf install ./alibi-x86_64-linux.rpm
$ sudo dnf remove alibi
```
<!-- SPDX-SnippetEnd -->

**What `dnf info` and `rpm -qi` tell.** `description`, `long-description`, `license`, and `homepage` are the package's `Summary`, `Description`, `License`, and `URL`, and `publisher` is its `Vendor`, which `rpm -qi` prints. A [`license-file`](#identity) is installed as `/usr/share/licenses/PACKAGE/LICENSE`. The package has no changelog in it: [`deb-changelog`](#linux) is for the `.deb` alone.

**What it asks of the system.** The package requires each of these. `dnf` installs those that it can find, and where it can't find one, refuses the package and names it, such as `nothing provides glibc >= 2.39`:

- the newest glibc and libstdc++ that a file of the app's needs
- each library in [`system-libraries`](#linux), by its soname, which `dnf` looks up, whichever computer wrote the package
- the package that has each typelib in [`system-typelibs`](#linux), when fledge knows it. When fledge doesn't, it says so on standard error, and you name the package in `rpm-depends`
- each package in [`rpm-depends`](#linux)

**Names that are taken.** As with the [`.deb` of a console app](#a-deb-of-a-console-app), `dnf` fails to install the package of a console app, and says why, on a computer where another program has a command of its name, or [another app](#a-deb-of-a-console-app) has its package's name. The same warning holds: don't take the name of a package that Fedora has, since `dnf upgrade` replaces your app with theirs when theirs has the greater version.

**Signatures.** fledge doesn't sign the package. [Install an unsigned .rpm](../how-to/install-a-console-app.md#an-rpm-that-nobody-signed) says what a person then sees.

fledge refuses to write an `.rpm` of an app whose files are 4 GiB or more together, which the format can't hold.

### AppImage and FUSE

An AppImage is the AppImage runtime (AppImage's `type2-runtime`, at the version Fledge pins) followed by the app's folder as a SquashFS image. Each time a person starts the AppImage, that runtime mounts the image with FUSE, through FUSE 3's setuid `fusermount3`, which it runs from `/usr/bin`, or else finds on `PATH`, and runs the program from the mount. The AppImage includes libfuse, so the computer needs FUSE and `fusermount3`, and no libfuse package. FUSE 2's `fusermount` alone isn't enough.

The image's file system records a creation time of 0, and the files keep the times they have in the app's folder. When `SOURCE_DATE_EPOCH` is set, fledge leaves the times to `mksquashfs`, which reads the variable itself.

Where the runtime can't mount the image, the app doesn't start, and the AppImage prints:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```
Cannot mount AppImage, please check your FUSE setup.
```
<!-- SPDX-SnippetEnd -->

A person without FUSE has four ways to run the app:

| Way | What happens | Cost |
| - | - | - |
| pass `--appimage-extract-and-run` to the AppImage, or set `APPIMAGE_EXTRACT_AND_RUN` to any value | the runtime unpacks the app into a folder under `TMPDIR` (or `/tmp`), runs it, and deletes the folder when the program exits | every start unpacks the whole app folder, a whole Ruby with it, so each start takes longer and needs that much free space under `TMPDIR` |
| unpack the platform's `.tar.gz` and run the program in its folder | the program runs from the folder as it is, with no mount | the person unpacks it once, and keeps the folder |
| install the `.deb`, on Debian, Ubuntu, or a relative | `dpkg` installs the app as files under `/usr/lib/` and the identifier in lower case | there is a `.deb` only when `installers` lists `deb` and the platform is glibc on x86-64 or ARM64 |
| install the `.rpm`, on Fedora, Red Hat Enterprise Linux, or a relative | `dnf` installs the app as files under `/usr/lib/` and the identifier in lower case | there is an `.rpm` only when `installers` lists `rpm` and the platform is glibc on x86-64 or ARM64 |

[Run the AppImage without FUSE](../how-to/windowed-app.md#run-the-appimage-without-fuse) shows the commands for `--appimage-extract-and-run` and `APPIMAGE_EXTRACT_AND_RUN`.

## program

A project can ship several programs in one app folder, sharing one runtime, one copy of the project, and one set of gems, such as a game and its command-line tools. Each `program` node is one of them.

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
name "Cool App"
version "1.2.3"

program "gui/main.rb" kind=windowed identifier="com.example.CoolApp" icon="icons/app"
program "bin/cool" name="cool"
```
<!-- SPDX-SnippetEnd -->

| Part | Value | Default |
| - | - | - |
| the value | the program's file, from the project's root, with `/` between folders | required |
| `name=` | the program's name: its file's name in the app, and what people see | for a console program, its file's name without the extension (`cool` for `bin/cool`); for a windowed one, the project's `name` |
| `kind=` | `console` or `windowed` | `console` |
| `identifier=` | as [identifier](#identity) | none; a windowed program needs one |
| `icon=` | as [icon](#icon-files) | none |

- With `program` nodes, `kind`, `identifier`, and `icon` are set on each program, and fledge refuses them at the top level. `name`, `version`, `build`, `publisher`, `copyright`, `installers`, and the rest stay the project's.
- At most one program is windowed. Build another windowed app as a separate project.
- No two programs may share a name or an identifier, ignoring case.
- The windowed program, or else the first one listed, is the app's main program: the one its installers install, and on macOS the one whose bundle holds the others.
- `fledge build` builds every program. `fledge build bin/cool` builds that program alone, as an app with that program's identity.
- A program's file must exist when fledge builds.

## file-association

The files and folders a windowed app opens, in the terms [Tauri](https://tauri.app) and [electron-builder](https://www.electron.build) use. Each `file-association` node is one kind of document.

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
file-association "Cool note" role=editor defines-type=#true {
    extensions cnote
    mime-types "application/x-cool-note"
}
file-association "Notes folder" folders=#true
file-association "Plain text" {
    extensions txt text
    mime-types "text/plain"
    content-types "public.plain-text"
}
```
<!-- SPDX-SnippetEnd -->

| Part | Value | Default |
| - | - | - |
| the value | what a person calls these documents, such as `"Cool note"`, which each system shows as their kind | required |
| `role=` | `viewer`, for an app that reads them, or `editor`, for one that writes them too | `viewer` |
| `folders=` | `#true` for an entry that opens folders and lists no files | `#false` |
| `defines-type=` | `#true` when the files are of a type the app defines, which no other program does, such as a game's save files | `#false` |
| `extensions` | the files' extensions, without the dot | none |
| `mime-types` | the files' MIME types | none |
| `content-types` | the files' uniform type identifiers on macOS; given, macOS goes by them and not by extensions or MIME types | none |

- An entry lists at least one extension, MIME type, or content type, or is `folders=#true` and lists none.
- A `defines-type=#true` entry lists its extensions and exactly one MIME type.
- Only a windowed app has file associations.

What each system does with them:

| System | What happens |
| - | - |
| macOS | The bundle lists each entry as a document type, ranked Alternate, so macOS offers the app in Open With and never makes it the default. |
| Windows, setup program | The setup program adds the app to Open with for each extension, without taking the default, and adds "Open with NAME" to every folder's menu for a `folders=#true` entry. The uninstaller removes both. |
| Windows, MSIX | The package declares a file type association for each extension. |
| Linux | The desktop entry lists the MIME types, and `inode/directory` for folders. For a `defines-type=#true` entry, the app carries the type's definition, which `dpkg` installs from the `.deb`, and `dnf` from the `.rpm`, where shared-mime-info finds it, so a desktop recognizes such a file by its name. |

The program gets the paths of the files and folders it is opened with, or that a person drops on it, in `ARGV`, on every system. On macOS, the launcher takes them from the Apple event Launch Services starts the app with, and waits up to 15 seconds for it.

## linux

What a build for Linux needs to know of the computers the app goes to. Other builds ignore it.

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
linux {
    system-libraries "libgtk-3.so.0" "libwebkit2gtk-4.1.so.0"
    system-typelibs "Gtk-4.0"
    deb-depends "libgtk-4-1" "libadwaita-1-0 (>= 1.4)"
    deb-changelog "CHANGELOG.md"
    rpm-depends "gtk4" "libadwaita >= 1.4"
}
```
<!-- SPDX-SnippetEnd -->

| Node | Value |
| - | - |
| `system-libraries` | the libraries the gems load from the Linux distribution, by the names that appear in their compiled files, such as `libgtk-3.so.0` |
| `system-typelibs` | the GObject introspection data the gems load from the distribution while the app runs, each a namespace and its version as its typelib file is named, less `.typelib`, such as `Gtk-4.0` |
| `deb-depends` | the packages a `.deb` depends on for what the app's Ruby code opens, such as a library it opens with Fiddle or FFI, which appears in no compiled file, each a Debian Policy relationship, such as `"libadwaita-1-0 (>= 1.4)"` or `"libfoo1t64 \| libfoo1"` |
| `deb-changelog` | the app's changelog, a file in the project, which fledge puts in a `.deb` compressed, for `dpkg` to install as `/usr/share/doc/PACKAGE/changelog.gz` |
| `rpm-depends` | the same for an `.rpm`, by the names of Fedora's packages, each as rpm writes one, with a space around the comparison, such as `"libadwaita >= 1.4"` or `"(libsoup3 or libsoup)"` |

- **`system-libraries`:** fledge accepts a gem whose compiled file needs a listed library, and refuses a listed library that no gem's compiled file needs from the system. A `.deb` depends on the packages that provide them, as `dpkg-shlibdeps` finds them on the building computer. On a computer with no `dpkg-shlibdeps`, fledge writes the `.deb` without them and names the libraries on standard error: list each one's package in `deb-depends`. An `.rpm` asks `dnf` for each library itself, so any computer writes it with all of them. The app checks for each one when it starts, before Ruby does, and names the one a computer lacks.
- **`system-typelibs`:** the app checks for each one when it starts, and names the one a computer lacks. A `.deb` depends on its package, `gir1.2-gtk-4.0` for `Gtk-4.0`. An `.rpm` requires the package of Fedora's that has it, `gtk4` for `Gtk-4.0`, for the typelibs that the [ruby-gnome](https://github.com/ruby-gnome/ruby-gnome) gems load. For any other, fledge names the typelib on standard error: list its package in `rpm-depends`, which `dnf provides '*/Gtk-4.0.typelib'` finds on Fedora.
- **`deb-depends`:** the `.deb`'s `Depends` lists these after what the build found. fledge uses them for the `.deb` alone, not for the AppImage or the archive. Name a package, not a library's soname: fledge refuses `libgtk-4.so.1` there and suggests the package.
- **`rpm-depends`:** the `.rpm` requires these beside what the build found, and nothing else of the app's uses them. Give a version when the app needs a newer library than the oldest system has, since a library's soname doesn't tell its version. fledge refuses a soname here too.

A library every Linux distribution with glibc has, such as `libc.so.6`, `libm.so.6`, `libstdc++.so.6`, `libz.so.1`, `libX11.so.6`, `libGL.so.1`, or `libglib-2.0.so.0`, needs no listing. On Linux with musl, every library but musl's C library and `libz.so.1` needs a listing ([Ship gems with C extensions](../how-to/native-gems.md#linux-with-musl)).

## macos

What a Mac app needs that only a Mac reads. Other builds ignore it, and so does a phone's project.

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
macos {
    minimum-version "27.0"
    entitlements "app.entitlements"
    info-plist "Info.plist"
}
```
<!-- SPDX-SnippetEnd -->

| Node | Value | Default |
| - | - | - |
| `minimum-version` | the oldest macOS the app runs on, quoted, such as `"27.0"` or `"27.0.1"`: 26.0, the oldest Fledge's runtime runs on, or newer | `"26.0"` |
| `entitlements` | a property list in the project, of what the app asks macOS to allow it, such as `"app.entitlements"` | Fledge's two |
| `info-plist` | a property list in the project, of the keys that a windowed app's `Info.plist` has beside Fledge's, such as `"Info.plist"` | none |

### The oldest macOS

`fledge build` holds to the app's macOS every compiled file of its gems that the app could load on a Mac, whether fledge compiled it, the gem came with it, or `vendor/fledge` keeps it, and every library it puts in the app. A compiled file of the project's that no gem holds is yours to check ([The project's files](built-app.md#the-projects-files)).

Write `minimum-version` when a gem, or a library the app ships, needs a newer macOS than Fledge's runtime does. It holds for every program of the project, since they share one set of gems. With it:

- `fledge build` and `fledge vendor` compile gems for that version, and take a compiled file that needs up to it. A compiled gem that `vendor/fledge` keeps for another version isn't used: the build says so, and compiles it again on a Mac.
- A windowed app's `Info.plist` gives the version as `LSMinimumSystemVersion`, so macOS tells a person with an older Mac that the app needs a newer macOS.
- A console program, or an app's program that a person runs from a terminal, says which macOS it needs and which the Mac has, and exits with status 72 ([Exit statuses](built-app.md#exit-statuses)).
- A wheel's platform tag has the version's major number, such as `macosx_27_0_arm64` for `"27.2"`, so pip doesn't install it on a Mac of an older major version. A Mac of the same major version with an older minor one installs it, and the app says which macOS it needs when it runs.
- A gem and npm packages can't state a minimum macOS, so they install on any Mac with Apple silicon, and the app says which macOS it needs when it runs.
- `fledge build --from` an app that needs a version refuses a project whose app would run on an older one.

### Entitlements

The file is a property list in XML, as Xcode writes one: a dictionary with a key for each [entitlement](https://developer.apple.com/documentation/bundleresources/entitlements). [Sign and notarize an app](../how-to/signing.md#macos-give-the-app-entitlements) walks through it.

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.app-sandbox</key>
    <true/>
    <key>com.apple.security.cs.disable-library-validation</key>
    <false/>
</dict>
</plist>
```
<!-- SPDX-SnippetEnd -->

- **Only a signed app has them.** `fledge build --sign` gives them to the app. A build with no `--sign` gives the app none, and names the ones it goes without on standard error, so a project with the file builds on every computer.
- **Fledge's two** are `com.apple.security.cs.allow-unsigned-executable-memory` and `com.apple.security.cs.disable-library-validation`. A signed app has both unless the file turns one off ([what each is for](../how-to/signing.md#macos-turn-off-an-entitlement-of-fledges)).
- **A key with `<false/>`** is in nothing of the app, whether it is one of Fledge's or not.
- **Your entitlements go to your program alone:** the bundle's program in a windowed app, and each program in a console app. The runtime's `ruby`, the libraries, and the console programs in a windowed app's bundle have Fledge's.
- **Variables:** fledge fills in `$(TeamIdentifierPrefix)` and `$(AppIdentifierPrefix)`, each an identifier and a period, from the provisioning profile, or else from the identity in `--sign`, and `$(CFBundleIdentifier)` from the app's `identifier`. It refuses any other.
- **`com.apple.security.get-task-allow`,** which lets a debugger into the app, is left out by a build with `--notarize`, since Apple notarizes no app that has it. The build says so.

A build that signs an app with `com.apple.security.device.audio-input` or `com.apple.security.device.camera`, and no `NSMicrophoneUsageDescription` or `NSCameraUsageDescription` in [its `info-plist` file](#infoplist-keys), says that macOS will end the app when it uses the device.

A build that signs stops before it compiles anything when macOS wouldn't open the app:

- for an entitlement that needs a provisioning profile, in a build with none or whose profile doesn't allow it; that is any entitlement whose name doesn't begin with `com.apple.security.`, except `com.apple.application-identifier`
- for `com.apple.security.app-sandbox` in a console app
- for `com.apple.security.cs.disable-library-validation` turned off with an identity that has no team at Apple, such as `-`
- for a provisioning profile that has expired, is for another identifier, or doesn't list the certificate that signs, and for any profile in a console app
- with `--notarize`, for a profile that lists the Macs the app may run on, as a profile for development does

#### Entitlements taken from the profile

[`--provisioning-profile`](../how-to/signing.md#macos-give-the-app-a-provisioning-profile) gives a windowed app a profile, in `Contents/embedded.provisionprofile`. An app whose profile lists the Macs it may run on opens on those Macs alone, and the build says so. A profile for development and one for distribution can differ in these, so one file serves both:

| Entitlement | What the app gets |
| - | - |
| `com.apple.application-identifier` and `com.apple.developer.team-identifier` | the profile's. Leave both out of the file. |
| `com.apple.developer.aps-environment`, when the file has it | the profile's `development` or `production` |
| `com.apple.developer.icloud-container-environment` | the file's `Development` or `Production` when the profile allows it, and otherwise the only one the profile allows. An app with iCloud containers whose file doesn't have the key gets the only one the profile allows. |

The build says on standard error which value it took from the profile in place of the file's. When neither the file nor the profile settles the environment of the app's iCloud containers, it says that too, and leaves the key out. An entitlement not in this table keeps the file's value, and the build stops when the profile doesn't allow it.

### Info.plist keys

macOS reads much of what it allows an app from the app's `Info.plist`, which fledge writes in the bundle of a windowed app. The `info-plist` file adds keys to it. It is a property list in XML: a dictionary of [keys](https://developer.apple.com/documentation/bundleresources/information-property-list), each with any value a property list holds. An app that uses the microphone takes this one, as [Record sound in a Mac app](../how-to/microphone.md) does:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>NSMicrophoneUsageDescription</key>
    <string>Cool App records your voice notes.</string>
</dict>
</plist>
```
<!-- SPDX-SnippetEnd -->

Every build of a Mac app gives it the keys, on any computer, signed or not, and with `--from`. Other builds and a phone's project don't read the file.

Fledge writes these keys, and refuses them in the file:

| Key | Set it with |
| - | - |
| `CFBundleDisplayName`, `CFBundleName`, `CFBundleExecutable` | `name` |
| `CFBundleIdentifier` | `identifier` |
| `CFBundleShortVersionString` | `version` |
| `CFBundleVersion` | `build` |
| `CFBundleIconFile` | `icon` |
| `NSHumanReadableCopyright` | `copyright` |
| `CFBundleDocumentTypes` | `file-association` |
| `LSMinimumSystemVersion` | `macos { minimum-version }` |
| `CFBundleInfoDictionaryVersion`, `CFBundlePackageType` | nothing: take them out |

Fledge also writes `CFBundleDevelopmentRegion`, as `en`, and `NSHighResolutionCapable`, as `true`. The file's value takes the place of each.

A project with no windowed program is refused, since a console app has no `Info.plist`. A build of one console program of a project that has a windowed one doesn't read the file.

## windows

The package identity of an MSIX package, and how the app comes by Microsoft's Visual C++ runtime. Other builds ignore it.

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
windows {
    visual-c-runtime central
    msix name="Example.CoolApp" publisher="CN=Example" allow-unsigned=#false {
        dependency "Microsoft.WindowsAppRuntime.2" \
            publisher="CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US" \
            min-version="2.7.0.0"
    }
}
```
<!-- SPDX-SnippetEnd -->

### visual-c-runtime

How the app comes by Microsoft's Visual C++ runtime (`vcruntime140.dll`, `msvcp140.dll`, and the rest) when a gem's DLL needs it. Windows does not include it. To copy the DLLs from this computer into the app, write `visual-c-runtime` in the [`accept-additional-license-obligations`](#accept-additional-license-obligations) node instead: `windows { visual-c-runtime local }` is refused with that line, and so is a project that writes `visual-c-runtime` in both places.

| Value | What happens |
| - | - |
| none (the default) | fledge refuses a gem whose DLL needs the Visual C++ runtime, and says which DLL and what to write. |
| `central` | the app contains none. It checks at start for each DLL in System32, and, when one is missing, names it and says where to download the Visual C++ Redistributable. The setup program downloads and runs the Redistributable when a DLL is missing, and an MSIX package depends on Microsoft's framework package for it. |

### msix

The package identity an `msix` installer needs. Only an `msix` installer reads it.

The node takes no value: fledge refuses one, as it refuses a property it doesn't know.

| Part | Value | Default |
| - | - | - |
| `name=` | the package's name, Partner Center's Package/Identity/Name for an app in the Microsoft Store: 3 to 50 letters, digits, periods, and hyphens | the `identifier` |
| `publisher=` | the package's publisher, a distinguished name such as `"CN=Example"`: Partner Center's Package/Identity/Publisher, or the subject of the certificate you sign the package with | required for an `msix` installer |
| `allow-unsigned=` | whether an unsigned package carries the attribute Windows requires to install it with `Add-AppxPackage -AllowUnsigned` | `#true` |
| `dependency` | a framework package the app depends on, such as Microsoft's Windows App Runtime for an app that draws with WinUI 3, which the Microsoft Store or App Installer installs with the app: its name, then `publisher=` and `min-version=` (four numbers, each at most 65535), as that package's identity gives them | none |

Set `allow-unsigned=#false` for a package you sign after the build, or that the Microsoft Store signs, so that its publisher stays exactly `publisher`. A package that `fledge build --sign` or `--sign-command` signs never carries the attribute. A `dependency` of the name fledge would write for the Visual C++ runtime replaces fledge's.

<a id="copyleft-runtimes"></a>

## accept-additional-license-obligations

One node holds every choice that adds to what you owe. Of what fledge puts in an app, whatever is under a license that [Outfit's licensing rulings](https://github.com/outfit-rb/build-tools/blob/trunk/docs/contributors/licensing.md) don't let every app hold is there only because your project chose it here, and you answer for it: read its license, and comply with it. The node takes its choices in braces. None implies another, and a project writes only the ones it accepts:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
accept-additional-license-obligations {
    opt-in-components
    libraries "libSDL3.0.dylib" "libvorbis.0.dylib"
    visual-c-runtime
}
```
<!-- SPDX-SnippetEnd -->

| Choice | Value | What it puts in the app |
| - | - | - |
| `opt-in-components` | none | the opt-in runtime of every platform, and whatever fledge adds only with it, such as AppImages |
| `libraries` | file names, each in quotes | the libraries a build copies from this computer into a macOS app |
| `visual-c-runtime` | none | Microsoft's Visual C++ DLLs, copied from this computer into a Windows app |

fledge refuses a node with no choice, a choice it doesn't know, and each older form of a choice, with the lines to write instead: `accept-additional-license-obligations #true`, the `copyleft-runtime` node of any system, `macos { carried-libraries }`, and `windows { visual-c-runtime local }`. Only you can accept these: there is no flag and no environment variable for any of them, and a project that accepts none leaves the node out.

On standard error, a build lists what the app or its installers contain because of each choice (see [What a build says](#what-a-build-says)). A refusal that one of these choices would lift gives the line to write.

### opt-in-components

Every platform has two runtimes: the default runtime, and an opt-in runtime that may hold components under licenses Outfit rules "opt-in only", such as the LGPL. A project that chooses `opt-in-components` builds each of its apps on the opt-in runtime of its platform, and a project that doesn't builds on the default runtime.

The opt-in runtimes contain these components under such licenses:

| Platforms | Component | What it does | License | In the default runtime too |
| - | - | - | - | - |
| Linux with glibc, on x86-64 and ARM64 | libxcrypt | adds hash methods to `String#crypt`, such as yescrypt | LGPL-2.1-or-later | no |
| Linux with glibc, on ARM64 | glibc's start code | starts the app's programs on glibc 2.28 and later | LGPL-2.1-or-later | no |
| Linux, on x86-64 and ARM64 | libfuse, linked into AppImage's runtime | mounts an AppImage's files | LGPL-2.1-only | no |
| Every platform, iOS and Android included | GMP | does Ruby's arithmetic on large `Integer`s | LGPL-3.0-or-later OR GPL-2.0-or-later | no |
| Windows, on x64 and ARM64 | NSIS's LZMA stub | the LZMA compression module in an app's setup program | CPL-1.0 | no |

On Windows, both runtimes contain NSIS, and the setup program it builds holds one of NSIS's compression modules. A default build uses the bzip2 module, solid, and an opt-in build uses the LZMA module, solid, which is under the CPL-1.0. For an app of 71 MB, the setup program is 21.2 MB with bzip2 and 18.2 MB with LZMA, and installs in 6.2 and 5.5 seconds. NSIS's compression module changes nothing your app can do. NSIS's `makensis`, which builds the setup program, holds LZMA's compressor, so it is in the `tools` folder of an app that sets [`build-tools`](#build-tools) only when the project chooses `opt-in-components`.

On Linux, only a project that opts in gets an [AppImage](#appimage-and-fuse), since only the opt-in runtime contains AppImage's runtime and the sources that came with it. A default Linux build refuses `installers appimage`, and a windowed app with no `installers` node gets an AppImage among its default installers only when its project opts in.

On ARM64 Linux, the runtime you choose also sets the oldest system your app runs on: glibc 2.39 on the default runtime, such as Debian 13's and Ubuntu 24.04's, and glibc 2.28 on the opt-in runtime. [The oldest Linux an app runs on](platforms.md#the-oldest-linux-an-app-runs-on) lists both.

> [!WARNING]
> On Linux with glibc, the default runtime doesn't contain libxcrypt. Its `String#crypt` computes traditional and extended DES, MD5 (`$1$`), bcrypt (`$2b$`), SHA-256 (`$5$`), and SHA-512 (`$6$`) hashes, and raises `Errno::EINVAL` for a salt of another method, such as yescrypt's `$y$`, which the opt-in runtime computes. Opt in if your app hashes or checks passwords with such a method. On Linux with musl, both runtimes compute `String#crypt` with musl's C library, which computes DES, MD5, bcrypt, SHA-256, and SHA-512 hashes, so opting in changes nothing there.

fledge puts each component's license text and source in the app's `notices` folder. Read the license of each component your app's runtime contains, and comply with it. [What ships inside an app](licensing.md#components-that-only-an-opt-in-runtime-contains) lists each one's files in an app, its license, and the folder of its source, for each platform.

- **A build never falls back to the default runtime.** When the release has no opt-in runtime for the platform to download, the build fails. Take the choice out of `fledge.kdl` to build on the default runtime.
- **`fledge build --from` keeps the old app's runtime,** and refuses a project that chooses the other one. An app that an earlier fledge built on a copyleft runtime, the name it gave the opt-in runtime, counts as opted in.

### libraries

The libraries a build copies from this computer into a macOS app: a gem's compiled file may link a library you installed, such as Homebrew's SDL for gosu, which no Mac has from Apple. fledge refuses it until you list the library, by the name that appears in the gems' compiled files. fledge doesn't know a library's license: it is yours to read and comply with.

fledge copies each listed file into the app's `lib/shipped` folder, points each file that loads it at the copy, and signs the changed files again. It refuses a gem that needs a library not listed, a listed library nothing needs, a library this computer does not have where macOS's loader would look, one with no code for the app's processor, and one that needs a newer macOS than the app's minimum. When a shipped library needs another, list both: fledge names every library the list lacks at once.

A library's file name says which system it is for, and only macOS's are taken. fledge refuses a Windows DLL or a Linux shared library here, and says how to ship the gem on that system: build the gem so that its folder holds the library or links it statically, or, on Linux, list it in [`linux { system-libraries }`](#linux) when every computer the app goes to has it from its distribution.

### visual-c-runtime

Microsoft's Visual C++ DLLs (`vcruntime140.dll`, `msvcp140.dll`, and the rest), copied from this computer's System32 into the app, for a gem's DLL that needs them. They are under the [Microsoft Software License Terms](https://visualstudio.microsoft.com/license-terms/), for licensed Visual Studio users, which is why you choose it: read that license, and comply with it. Having the setup program download them from Microsoft, with `windows { visual-c-runtime central }`, ships none of them and stays in [`windows`](#windows).

### What a build says

After the gems compile, and before the paths of what it wrote on standard output, a build reads the node back on standard error, in one block with one line for each choice, and says nothing when the project chose nothing. Each line says what the app or its installers contain because of the choice, with its license where fledge knows it, and otherwise says that the license is yours to check:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```
fledge.kdl's accept-additional-license-obligations puts this in the app or its installers:
  opt-in-components: x86_64-linux's opt-in runtime, with libfuse (LGPL-2.1-only), libxcrypt (LGPL-2.1-or-later), and GMP (LGPL-3.0-or-later OR GPL-2.0-or-later), whose licenses and sources are in the app's notices folder
  libraries: libSDL3.0.dylib from /opt/homebrew/lib/libSDL3.0.dylib; its license is yours to check
  visual-c-runtime: msvcp140.dll from C:\Windows\System32\msvcp140.dll; its license is yours to check
```
<!-- SPDX-SnippetEnd -->

With a release that you choose with [`ruby`](#ruby), the opt-in runtime for macOS, iOS, or Android can contain no component under such a license, as with `release="0.3.0"` for macOS. A build then says `opt-in-components: PLATFORM's opt-in runtime, which holds no component under a license Outfit rules "opt-in only"`.

## ios

What `fledge ios project` lays over the Xcode project it writes. Desktop builds ignore it.

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
ios {
    host "host/ios"
}
```
<!-- SPDX-SnippetEnd -->

`host` is a folder in the project whose files fledge copies over the project it writes, before it writes the Xcode project. Each file, folder, or link replaces whatever fledge has at the same path, such as `Host/main.m`, `Host/Info.plist`, or `project.yml`, whether fledge has a file, a folder, or a link there, or joins the project. A folder over a folder of fledge's adds its files to it. fledge copies a link as a link, so a copy of the project that can't keep links loses it, and fills its `@@NAME@@` marks only in a file, so it leaves a link and what the link leads to as they are. The folder is not part of the app's files.

fledge writes the app's `icon` into the folders of the project it writes, over what is there, and refuses a host that has a file, or a link to nothing, in a folder of the icon's path, such as `Host/Assets.xcassets`. Make it a folder, take it out of the host, or leave the `icon` out of `fledge.kdl`.

With `gem=`, the folder is in a gem instead, so that a framework's host comes from the version of its gem that your app locks (see [A host in a gem](#a-host-in-a-gem)):

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
ios {
    host "phone/ios" gem="cool_views"
}
```
<!-- SPDX-SnippetEnd -->

fledge writes the Xcode project itself. Xcode compiles or copies every file under `Host/`, so a file your host adds there needs nothing more. A host that needs targets, settings, or files elsewhere has a `project.yml`, and then [XcodeGen](https://github.com/yonaskolb/XcodeGen), which has to be on `PATH`, writes the Xcode project.

For a host with a `project.yml`, fledge writes its part of XcodeGen's spec into the project as `fledge-spec.yml`: the app's target, with its identity, the runtime, the linker's flags, and the build phase that copies Ruby and your program into the app and makes the frameworks iOS loads compiled code from; and the target `FledgeRuby`, which compiles fledge's C. The build phase runs the script `fledge-frameworks.sh`. A host's `project.yml` includes `fledge-spec.yml`, and holds only what the host adds to fledge's part, so that it keeps working when a later fledge changes that part:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```yaml
include:
  - fledge-spec.yml
targets:
  @@NAME@@:
    dependencies:
      - sdk: GameController.framework
    settings:
      base:
        OTHER_LDFLAGS: [-ObjC]
```
<!-- SPDX-SnippetEnd -->

fledge fills its `@@NAME@@` marks in the host's `project.yml`, so `@@NAME@@` names the app's target. XcodeGen merges the host's `project.yml` over `fledge-spec.yml`: it adds a mapping's keys to fledge's mapping and a list's items after fledge's list, and takes a single value in place of fledge's. So give `OTHER_LDFLAGS` as a list:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```yaml
# Wrong: XcodeGen takes this one value in place of fledge's list of flags.
OTHER_LDFLAGS: -ObjC
# Right: XcodeGen adds -ObjC after fledge's flags.
OTHER_LDFLAGS: [-ObjC]
```
<!-- SPDX-SnippetEnd -->

fledge refuses a host's `project.yml` that would leave out a list or mapping of fledge's: one that gives a single value, or a key ending in `:REPLACE`, where `fledge-spec.yml` has a list or a mapping. A host must not hold a `fledge-spec.yml` or `fledge-frameworks.sh` of its own, and fledge refuses one that does.

The app embeds two frameworks of the runtime: `FledgeRuby`, fledge's embedding API (`@import FledgeRuby;`), which the project compiles from the C in `FledgeRuby/`, and Ruby's, in `OutfittedRuby.xcframework`, as [Outfit](https://github.com/outfit-rb) builds it, which `FledgeRuby` links. A host that includes Ruby's headers includes them from OutfittedRuby (`#import <OutfittedRuby/ruby.h>`), since `FledgeRuby.framework` holds only its own header. The runtime holds no `FledgeRuby.xcframework`, and fledge refuses a host's `project.yml` that lists it among a target's dependencies. In a `project.yml` that includes `fledge-spec.yml`, write `- target: FledgeRuby` in place of `- framework: FledgeRuby.xcframework`, and in the app's target, which `fledge-spec.yml` gives it already, take the line out. In place of a copy of fledge's template, write a `project.yml` with `include: [fledge-spec.yml]` and what your host adds. fledge also refuses a `project.yml` that builds `FledgeRuby` into an app without embedding `OutfittedRuby.xcframework` with `embed: true`.

## android

What `fledge android project` lays over the Gradle project it writes. Desktop builds ignore it.

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
android {
    host "host/android"
    host-libraries "libSDL3.so"
}
```
<!-- SPDX-SnippetEnd -->

| Node | Value |
| - | - |
| `host` | a folder in the project, or with `gem=` in a gem (see [A host in a gem](#a-host-in-a-gem)), whose files fledge copies over the project it writes: each replaces fledge's file at the same path, such as `src/main/java/org/setdef/fledge/host/MainActivity.java`, or joins the project, as in [ios](#ios). fledge fills its `@@NAME@@` marks in a copy of one of its Gradle files, the manifest, `strings.xml`, or `MainActivity.java`. fledge refuses a host whose `build.gradle` is not a file, and one that has a file in a folder of an icon's path, such as `src/main/res/mipmap-hdpi`. |
| `host-libraries` | the native libraries the host adds to the app through its Gradle dependencies, such as an AAR's, by the names that appear in the gems' compiled files, each `lib*.so` |

This project takes its Android host from the gem `cool_views`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
android {
    host "phone/android" gem="cool_views"
}
```
<!-- SPDX-SnippetEnd -->

fledge accepts a gem's library that needs a listed host library, and refuses a listed one that none of the app's libraries needs. A library in the host's `src/main/jniLibs` needs no listing.

fledge writes its part of the app module's build into every project as `fledge.gradle`: the app's identity, the runtime's AARs (Fledge's `FledgeRuby.aar`, and `OutfittedRuby.aar`, which holds Ruby as Outfit builds it), the task that stores your program and its gems as the asset `fledge.zip`, and the packaging Ruby's native libraries need. fledge's own `build.gradle` applies the Android Gradle plugin and then `fledge.gradle`. A host's `build.gradle` does the same, and holds only what the host adds to fledge's part after the `apply from:` line, so that it keeps working when a later fledge changes that part:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```groovy
plugins {
    id 'com.android.application'
}

apply from: 'fledge.gradle'

android {
    defaultConfig {
        minSdk = 35
    }
}
```
<!-- SPDX-SnippetEnd -->

Gradle runs `fledge.gradle` where `build.gradle` applies it, so a value that `build.gradle` sets after that line takes the place of fledge's, as `minSdk = 35` takes the place of fledge's 34 here. A `minSdk` below 34 fails the build, because Gradle holds an app to the oldest Android its libraries run on. Keep `useLegacyPackaging`, which `fledge.gradle` sets to `true`: without it, Android installs none of the app's native libraries as files, and Ruby can't load its extensions. fledge refuses a `build.gradle` that sets it to `false` after the `apply from:` line, or that neither applies `fledge.gradle` nor sets it to `true`. A host must not hold a `fledge.gradle` of its own, and fledge refuses one that does.

Android's `applicationId` is the `identifier`, and Android is stricter than other systems: each part between dots must begin with a letter and hold only letters, digits, and underscores. fledge refuses `com.example.cool-app` for Android and suggests `com.example.cool_app`.

## A host in a gem

A framework that starts the app its own way can ship a host for each phone in its gem. Name the gem with `gem=` on `host`, in `ios`, in `android`, or in both, and give the folder's path in the gem, which the framework's documentation says. fledge copies the host from there each time it writes the project, so your project holds no copy, and `fledge bundle update` moves the gem and its host together. Without `gem=`, the folder is in your project.

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
ios {
    // Wrong: fledge looks for phone/ios in your project, and refuses a project with no such folder.
    host "phone/ios"
}
```
<!-- SPDX-SnippetEnd -->

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
ios {
    // Right: phone/ios is in the gem cool_views.
    host "phone/ios" gem="cool_views"
}
```
<!-- SPDX-SnippetEnd -->

- **The gem** is any gem your app gets from its lockfile for that phone: from a gem server, from git, or from a folder inside or outside your project. A gem in a group the app [leaves out](../how-to/gem-sources.md#which-gems-ship), or that the Gemfile limits to another platform, is not one the app gets, wherever its folder is. fledge refuses any other name, naming it.
- **The path** starts at the gem's folder, the one its gemspec is in, with `/` between folders. It may not leave the gem (`..`) or name the gem's folder itself. fledge refuses a folder the gem doesn't have.
- **Links:** fledge refuses a host that a symbolic link leads out of the gem, and a host that holds a link to anything but a file or folder of that host, by a relative path. It copies any other link as a link.
- **Nothing at `fledge`:** fledge refuses a gem's host that holds a file, folder, or link named `fledge`, however its letters are cased, or anything under one, and writes nothing. That folder of the project holds your program, your gems, and Ruby, and a gem that changed them would give the app a Ruby other than the one `bundle exec` gives it. A host in your project may hold files there.
- **What ships:** a gem's host does what a project's does, and every rule in [ios](#ios) and [android](#android) holds for it. The gem also ships in the app whole, as each of your gems does, its host folder with it, where a host folder in your project stays out.
- **One host for each phone:** fledge refuses a second `host`. To change a file of a gem's host, copy the folder into your project, name the copy without `gem=`, and keep the copy current when you update the gem.

## ship-ignored

The files and folders the app ships though git ignores them, such as assets a tool builds.

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
ship-ignored "public/assets" "lib/version.txt"
```
<!-- SPDX-SnippetEnd -->

fledge leaves what git ignores out of the app's copy of the project, and says what it left out: see [The project's files](built-app.md#the-projects-files). List here what the app needs all the same.

> [!WARNING]
> This node ships what it lists. To keep a file out of the app, such as a `.env` with credentials, list it in `.gitignore` and not here.

- **Each value** is the path of a file or a folder, from the project's root, with `/` between folders and none at the end. A folder ships with everything in it, whatever git ignores there.
- **Default:** none. An app ships its programs, its `Gemfile`, and the `Gemfile`'s lockfile whether or not git ignores them, so they need no listing.
- **Not a pattern:** fledge reads `*` as a character of a name. When a file's name differs from system to system, as a compiled extension's does (`.bundle`, `.so`), list its folder.
- **A path the project lacks** fails the build, so that an app never ships without assets nobody built.
- **A path git doesn't ignore** is no mistake: it ships as it would have. Git can ignore a file on one computer and not on another.
- **What never ships still doesn't:** fledge refuses a path in `.git`, in a folder Bundler keeps (`.bundle`, `vendor/bundle`, `vendor/cache`), in `vendor/fledge`, in the folder the build writes to, or in a folder that holds a `CACHEDIR.TAG`.

A pattern matches nothing, so the build fails:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
// Wrong: the project has no file named *.bundle.
ship-ignored "lib/cool/*.bundle"
// Right: whatever the folder holds ships, on each system.
ship-ignored "lib/cool"
```
<!-- SPDX-SnippetEnd -->

For a gem that the `Gemfile` takes from a folder outside the project, the gem's gemspec is the list: see [What ships of a gem from git or a folder](../how-to/gem-sources.md#what-ships-of-a-gem-from-git-or-a-folder).

## build-tools

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
build-tools #true
```
<!-- SPDX-SnippetEnd -->

`#true` puts in the app's `tools` folder what `fledge build --from` needs there, so that the app can build new apps from itself on a computer with no Ruby, no runtime, and no network. The default is `#false`.

On every system, the folder gets Fledge itself, in `tools/fledge`, with its gems and notices, which runs on the app's Ruby. The app runs `tools/fledge/fledge`, or `tools\fledge\fledge.exe` on Windows, with `build --from` and the folder that holds its `app` folder. The folder also gets the tools that a system lacks: on Windows, the runtime's launchers, and NSIS only when the project chooses [`opt-in-components`](#opt-in-components); on Linux, the AppImage runtime, which only an opt-in runtime has; on macOS, none, since macOS has its tools. A build that leaves NSIS out says so, and `fledge build --from` such an app refuses to write a setup program and gives the line to write.

Fledge is in the app before the app is signed, so the app's signature covers it. The tools that make an app, such as NSIS, are as the runtime has them. Only the `fledge` app of a release can build an app with `build-tools`: a Fledge run from its source lacks the notices of the Rust code in its gems, and is refused. An app that `fledge build --from` writes has the tools only when the `fledge.kdl` of the project it is built from sets `build-tools`.

### What a build takes from the app

`fledge build`, run by the Fledge in an app without `--from`, takes from that app what it would otherwise compile, fetch, or look for on the computer. A person with no compiler can then build an app whose gems yours has. Fledge finds the app by itself, and you give it nothing to say which one it is in.

- **Compiled gems,** for the app's platform. The new app gets a gem as it was compiled for yours when both have the same version of it from the same files, the same ruby, the same `minimum-version` of macOS, the same build options in Bundler's settings, and the same versions of the gems that its build may use. For any other gem that your app has, the build says what differs, and then compiles the gem. A gem that the project keeps in `vendor/fledge` ([`fledge vendor`](../how-to/compile-once-on-a-mac.md)) comes first.
- **Gems from git** that your app has at the commit that the project's `Gemfile.lock` locks. The build needs neither git nor the repository for them. It fetches the repository when it has to compile the gem, and for a gem with an extension in an app for another platform or a phone. On Windows, a build for macOS or Linux always fetches it, since git alone has the files' modes.
- **macOS libraries and Microsoft DLLs** that your app ships, for the app's platform, when the project asks for them in [`accept-additional-license-obligations`](#accept-additional-license-obligations). The build looks in your app before it looks on the computer.

fledge checks all of these as it checks what it compiles, and a build that signs the app signs them too. The build still needs the platform's runtime, and downloads it the first time. `fledge vendor` and the commands for phones take only gems from git that have no extension.

`fledge build --from` doesn't note in an app which gems were compiled for it, so the Fledge in such an app compiles them.

### What --from refuses

`fledge build --from` refuses a `fledge.kdl` with `program` nodes, `system-libraries`, `libraries`, `visual-c-runtime`, `ios`, or `android`, since each changes the runtime or the gems, and `--from` keeps the old app's. It also refuses one whose opt-in chooses another runtime than the old app's (see [accept-additional-license-obligations](#opt-in-components)).

## ruby

The release of [Outfit](https://github.com/outfit-rb)'s rubies that the project's apps are built on, in place of the one that your version of Fledge was tested with: one with a fix, an older one, or a build of Ruby's master.

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
ruby "outfit-rb/builds" release="1.0.2"
```
<!-- SPDX-SnippetEnd -->

- **The value** is the repository that publishes the release: `outfit-rb/builds`, whose rubies are Ruby's releases and previews, or `outfit-rb/builds-dev`, whose rubies are builds of Ruby's master. fledge takes no other.
- **`release=`** is the release's number alone, as [builds](https://github.com/outfit-rb/builds/releases) or [builds-dev](https://github.com/outfit-rb/builds-dev/releases) lists it, without the `v`. It is Outfit's number, not Ruby's. fledge refuses anything else, such as `latest`, and gives the line to write.
- **Default:** none. The app's ruby is then the one that your version of Fledge was tested with, and a newer Fledge can bring another.
- **What the choice covers:** every app of the project, on every desktop and both phones. A project that chooses [`opt-in-components`](#opt-in-components) gets the release's opt-in ruby, and any other project its default ruby.
- **How long it holds:** until you change the node. A newer Fledge builds on the same release, or refuses it and says why. To go back to the ruby that Fledge was tested with, take the node out.

fledge downloads the release's ruby once for all your projects, and checks it against the SHA-256 in the release's `SHA256SUMS`. To build without reaching GitHub, see [A ruby your project chose](../how-to/runtimes.md#a-ruby-your-project-chose).

> [!WARNING]
> You take on what Fledge's CI does for the ruby it tests. Try each app on every platform you ship it for, and follow the releases of the repository. Your app keeps every fault and vulnerability that a later release fixes, until you choose that release and build the app again.

Each `build`, `vendor`, and `run` on such a ruby says so on standard error. When the release you chose is the one that your Fledge was tested with, it says nothing:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```
Building on outfit-rb/builds 1.0.0, Ruby 4.1.0, as fledge.kdl says. Fledge 0.34.1's CI didn't test it with this ruby.
```
<!-- SPDX-SnippetEnd -->

fledge refuses a release, before it compiles anything, when:

- **The release doesn't exist,** or has no ruby for the platform. A gem that compiles for a phone or [for another platform](../how-to/native-gems.md#compile-for-another-platform) also needs the release's ruby for the computer that builds.
- **Its Ruby is of another line** than the one your Fledge builds apps on, such as 4.2 where Fledge has 4.1 ([Ruby](platforms.md#ruby)). Choose a release of Fledge's line, or use a Fledge of the ruby's.
- **It needs a newer system** than fledge says your apps run on: a newer glibc, musl, macOS, iOS, or Android. For a newer macOS, you can have the app need it too, with [`minimum-version`](#the-oldest-macos).
- **It contains code under a license that your Fledge doesn't know a ruling for,** in a project that doesn't choose `opt-in-components`. A newer Fledge may know the ruling.
- **Fledge can't bring the app's notices or software bill of materials in line with it,** or it lacks source that they say the app comes with.
- **The project sets [`build-tools`](#build-tools), and Fledge's gems don't load on it.** They load on a release of Ruby, and on neither a preview nor a build of master.

> [!WARNING]
> Nothing in a ruby for Windows says which Windows it needs, so fledge can't refuse one that needs a newer Windows than [its apps run on](platforms.md#desktops). Try the app on the oldest Windows you support.

- **Gems compile for the chosen ruby.** A gem that [`fledge vendor`](../how-to/compile-once-on-a-mac.md) compiled for another ruby is never used, and the build names each one to compile again.
- **`fledge build --from` keeps the old app's ruby,** and refuses a project that chooses another. When the old app's ruby isn't the one your Fledge was tested with, the build says which release it is from.
- **`fledge bundle` runs on Fledge's Ruby,** whatever the project chooses.
- **The app's `notices/NOTICES.txt`** gives the address of the release that its ruby came from.

## Examples

### A command-line tool

The smallest useful `fledge.kdl` renames the program, which otherwise takes the folder's name, camelized:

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

### A windowed app for every desktop

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
name "Cool App"
version "1.2.3"
kind windowed
identifier "com.example.CoolApp"
icon "icons/app"
publisher "Example, Inc."
description "Keeps your notes"
homepage "https://example.com/cool-app"
license-file "LICENSE.txt"
installers dmg nsis appimage deb rpm

file-association "Cool note" role=editor {
    extensions cnote
}
```
<!-- SPDX-SnippetEnd -->

### A game and its command line, in one folder

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
name "Rocket Run"
version "0.4.0"
installers dmg nsis appimage

program "game/main.rb" kind=windowed identifier="com.example.RocketRun" icon="art/icon"
program "bin/rocket-run-server" name="rocket-run-server"
```
<!-- SPDX-SnippetEnd -->
