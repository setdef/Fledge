# Fledge

Ship a Ruby app to people who don't use Ruby.

[![Release](https://img.shields.io/github/v/release/setdef/Fledge?sort=semver&color=e8a33d)](https://github.com/setdef/Fledge/releases/latest) [![CI](https://img.shields.io/github/actions/workflow/status/setdef/Fledge/ci.yml?branch=trunk&label=CI)](https://github.com/setdef/Fledge/actions/workflows/ci.yml?query=branch%3Atrunk) [![Downloads](https://img.shields.io/github/downloads/setdef/Fledge/total?color=e8a33d)](https://github.com/setdef/Fledge/releases) [![License: MIT](https://img.shields.io/github/license/setdef/Fledge?color=e8a33d)](#license)  
[![Apps for macOS, Windows, Linux, iOS, and Android](https://img.shields.io/badge/apps%20for-macOS%20%7C%20Windows%20%7C%20Linux%20%7C%20iOS%20%7C%20Android-e8a33d)](#compatibility) [![Ruby inside](https://img.shields.io/badge/dynamic/regex?url=https%3A%2F%2Fraw.githubusercontent.com%2Fsetdef%2FFledge%2Ftrunk%2Fruntime%2Fsources.yml&search=ruby-(%5Cd%2B%5C.%5Cd%2B%5C.%5Cd%2B%5B%5E%2F%5D*)%5C.macos%5C.tar&replace=%241&label=Ruby%20inside&color=cc342d&logo=ruby&logoColor=white)](docs/reference/built-app.md) [![Docs](https://img.shields.io/badge/dynamic/regex?url=https%3A%2F%2Ffledge.setdef.com%2Fdocs%2Fllms.txt&search=Fledge%20(%5CS%2B)&replace=%241&label=docs&color=1d4ed8&logo=readthedocs&logoColor=white)](https://fledge.setdef.com/docs/) [![For agents: llms.txt](https://img.shields.io/badge/for%20agents-llms.txt-6d28d9?logo=markdown&logoColor=white)](https://fledge.setdef.com/docs/llms.txt)  
[![Forum: Discussion](https://img.shields.io/badge/forum-discussion-5865F2.svg?logo=discourse)](https://forum.setdef.com/tags/c/fledge/18/discussion) [![Forum: Bug Reports](https://img.shields.io/badge/forum-bug_reports-4954d5.svg?logo=discourse)](https://forum.setdef.com/tags/c/fledge/18/bug) [![Forum: Announcements](https://img.shields.io/badge/forum-announcements-3b44ac.svg?logo=discourse)](https://forum.setdef.com/tags/c/fledge/18/announcement) [![Certified Shovelware](https://justin.searls.co/img/shovelware.svg)](https://justin.searls.co/shovelware/)

Fledge builds the Ruby program you run with `ruby main.rb` or `bundle exec` into an app for macOS, Windows, or Linux, and writes the Xcode and Gradle projects of its iPhone and Android apps. The app holds a Ruby, your project, and the gems your program depends on, at the versions in `Gemfile.lock`, so the person who runs it needs no Ruby, and a Ruby they do have changes nothing in it. It is for Ruby developers who want to hand a command-line tool, a desktop app, a game, or a phone app to anyone, as people hand out programs written in Go, C#, Lua, or Dart.

Your program runs in the app as it runs under `bundle exec`: the app's Ruby is CRuby, with its standard library, its default and bundled gems, C extensions, and, on macOS, Linux, and Windows, YJIT. Fledge adds no module, method, or helper for your program to call, so the program you test with `ruby main.rb` is the program you ship. [Differences from `ruby main.rb`](docs/reference/differences.md) lists every difference your code can observe, on each platform.

## How Fledge compares

- **Ship to people who don't use Ruby.** With [`gem install`](https://guides.rubygems.org/command-reference/#gem-install), your users have to install the right Ruby first. With Fledge, they don't.
- **All of Ruby, not a subset.** With [mruby](https://mruby.org), your program embeds part of Ruby, without your `Gemfile`'s gems. With Fledge, your app runs all of [CRuby](https://www.ruby-lang.org/en/), gems included.
- **Use any gem.** [Traveling Ruby](https://github.com/trubygems/traveling-ruby) can't compile gems for Windows. You get only the native gems it prebuilt. With Fledge, any gem works on every desktop and phone.
- **Offer an installer on every desktop.** With [OCRAN](https://github.com/Largo/ocran/), your Mac and Linux users don't get an installer. With Fledge, your app gets a `.dmg` for macOS, an `.exe` or `.msix` for Windows, and a `.deb` for Linux, or an `.AppImage` too when your project [opts in to the opt-in runtime's licenses](docs/reference/fledge-kdl.md#opt-in-components).
- **Put your icon in their Dock and Start menu.** [Tebako](https://github.com/tamatebako/tebako) gives you a bare executable. With Fledge, your app is a Mac app, a Windows program, and a Linux desktop entry, each with your app's name and icon.
- **No terminal required.** With Traveling Ruby, your users have to know how to run a script in their terminal. With Fledge, they open your app like any other.
- **Terminals welcome, too.** Fledge lets you distribute your CLI or TUI via [mise](https://mise.jdx.dev), [Homebrew](https://brew.sh), and [scoop](https://scoop.sh), as [Publish your app through Homebrew, Scoop, WinGet, or mise](docs/how-to/package-managers.md) shows.
- **iPhone, iPad, and Android? Yes!** None of the rest put a full Ruby app on an iOS, iPadOS, or Android device. Fledge can.

## A first app

Here is a two-line program, `main.rb`, in a folder named `greet`:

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

Beside them is `fledge.kdl`, which says how the app presents itself, here with one line, the app's name. People type a command-line tool's name, so this one is lowercase:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
name "greet"
```
<!-- SPDX-SnippetEnd -->

In that folder, build it with `fledge`, which [Installation](#installation) puts on your `PATH`, then run the app with an empty environment, as on a computer with no Ruby. With Fledge 0.34.0, on x86-64 Linux:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge build
Downloading SHA256SUMS from https://github.com/setdef/Fledge/releases/download/v0.34.0
Downloading fledge-kit-0.34.0-x86_64-linux.tar.gz from https://github.com/setdef/Fledge/releases/download/v0.34.0
...
/home/you/greet/dist/greet-x86_64-linux.tar.gz
$ ls dist
CACHEDIR.TAG        greet-x86_64-linux.tar.gz
greet-x86_64-linux  greet-x86_64-linux.tar.gz.sha256
$ env -i PATH=/usr/bin:/bin dist/greet-x86_64-linux/greet Ada
Hello, Ada!
```
<!-- SPDX-SnippetEnd -->

`dist/greet-x86_64-linux` is the app, a folder you can move anywhere, and `greet` in it runs `main.rb`. The `.tar.gz` is that folder packed to send, with its SHA-256 beside it. The first build downloads the runtime, the Ruby that goes into the app, checks it, and keeps it in `~/.cache/fledge` for later builds. Without the `name` line, Fledge names the app for its folder, camelized, so the program would be `Greet`.

## Compatibility

`fledge build` builds for the computer it runs on. [`fledge build --target`](docs/reference/platforms.md#build-for-another-platform) also builds a Windows, Linux, or Mac app on another system, when none of its gems has to be compiled. When some have to be, `fledge build` [compiles them](docs/how-to/native-gems.md#compile-for-another-platform) for Windows and for Linux, and for a Mac app, a Mac [compiles them once](docs/how-to/compile-once-on-a-mac.md). Every other app is built on a computer of its platform, or a CI runner of it. A phone's project is written on a desktop and built with Xcode or Gradle.

| Platform | The app runs on | Build it on | You hand people |
| - | - | - | - |
| macOS | macOS 26.0 and later, on Apple silicon | a Mac with Apple silicon, or Linux or Windows for a console app when no gem has to be compiled | a `.tar.gz`, and a `.dmg` for a windowed app |
| Linux, glibc | glibc 2.28 and later on x86-64; 2.39 and later on ARM64, or 2.28 and later on its opt-in runtime | Linux, macOS, or Windows | a `.tar.gz`, and a `.deb` and an `.rpm` when `fledge.kdl` asks for them, with an AppImage for a windowed app when the project opts in |
| Linux, musl | Linux with musl 1.2.5 and later, such as Alpine 3.20, on x86-64 or ARM64 | Linux, macOS, or Windows | a `.tar.gz`, and an AppImage for a windowed app when the project opts in |
| Windows | Windows 11 and later, on x64 or ARM64 | Windows, macOS, or Linux | a `.zip`, and a setup program or an MSIX package for a windowed app |
| iOS and iPadOS | 15.0 and later | macOS, Linux, or Windows writes the project; a Mac with Apple silicon and Xcode 16 or later builds it | the app you build, sign, and submit from the Xcode project |
| Android | 14 (API 34) and later, on `arm64-v8a` and `x86_64` | a Mac with Apple silicon, x86-64 Linux, or x64 Windows, with the Android SDK | the app you build, sign, and bundle from the Gradle project |

Fledge has no runtime for an Intel Mac, for 32-bit Windows or Linux, and doesn't support Windows 10. On ARM64 Linux, an app runs on Debian 13, Ubuntu 24.04, AlmaLinux 10, and later, and on older systems once your project [opts in](docs/reference/fledge-kdl.md#opt-in-components) to the licenses of the opt-in runtime. A Linux app whose gems' compiled files need a newer glibc than its runtime's needs that glibc, or a build on an older Linux. [Platforms](docs/reference/platforms.md) lists each platform by its RubyGems name, its installers, and the tools a build runs on each system.

To build, you need:

- `fledge`, from [Installation](#installation), which carries the Ruby it runs on.
- For a project with a `Gemfile`, a `Gemfile.lock`, whose gems fledge ships. [`fledge bundle lock`](docs/how-to/gem-sources.md#run-bundler-with-fledge) writes it with Bundler 4.1.4, the Bundler in every runtime, with no Ruby installed.
- A C compiler, for a gem with a C extension: Xcode's command line tools on macOS (`xcode-select --install`), `gcc` and `make` on Linux, and MSYS2's toolchain on Windows, as [Ship gems with C extensions](docs/how-to/native-gems.md) says.
- [Git](https://git-scm.com), for a gem from git, and for a project in a git repository, which fledge asks what to leave out.
- The network, the first time you build for a platform, to download its runtime and your gems.

The person who runs the app needs nothing of Ruby.

The newest version of Fledge gets every fix. From 1.0.0 on, some older versions get fixes too: [the security policy](SECURITY.md#which-versions-get-fixes) says which, and until when.

## Installation

Download the archive of `fledge` for your computer from [the newest release](https://github.com/setdef/Fledge/releases/latest), such as `fledge-arm64-darwin.tar.gz` on a Mac or `fledge-x64-mingw-ucrt.zip` on Windows, check it against the release's `SHA256SUMS`, and unpack it. It makes one folder, such as `fledge-arm64-darwin`, with the `fledge` program at its top, the Ruby it runs on, and Fledge's gems: put that folder on your `PATH`. Installing it compiles nothing, and needs no Ruby. On a Mac:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```sh
curl -fLO https://github.com/setdef/Fledge/releases/latest/download/fledge-arm64-darwin.tar.gz
curl -fLO https://github.com/setdef/Fledge/releases/latest/download/SHA256SUMS
shasum -a 256 --check --ignore-missing SHA256SUMS
tar -xzf fledge-arm64-darwin.tar.gz
export PATH="$PWD/fledge-arm64-darwin:$PATH"
fledge --version
```
<!-- SPDX-SnippetEnd -->

[Install Fledge](docs/how-to/install-fledge.md) names the archive for each computer, and covers Linux, Windows, [mise](https://mise.jdx.dev), keeping `fledge` on your `PATH`, and an archive a browser downloaded on a Mac.

To upgrade, install the newer release's archive in place of the old one, and build your apps again: an app keeps the runtime it was built with. [The changelog](CHANGELOG.md) lists what changed in each release, and marks each breaking change.

A project that keeps Fledge in its `Gemfile`, as a gem from a release's tag, moves to the app: [Move a project from the gem](docs/how-to/install-fledge.md#move-a-project-from-the-gem) says how. Fledge is installed only as the app.

## Usage

### Build an app

`fledge build` builds the program in the current folder: every program listed in your `fledge.kdl`, or else the one executable your gemspec lists, or else `main.rb`. Give it a path to build another program or project, such as `fledge build bin/greet`. It writes into `dist`, or the folder you give `--out`, and prints the path of each archive and installer it wrote on standard output, one per line, so a script can read them. Everything else it says goes to standard error.

The app holds your project's folder, but for what git ignores there, such as a `.env`, and for `.git`, `.bundle`, `vendor/bundle`, `vendor/cache`, `vendor/fledge`, and build output such as `dist`. The build prints which ignored files it left out, and [`ship-ignored`](docs/reference/fledge-kdl.md#ship-ignored) in `fledge.kdl` lists those your app needs. The app also holds the gems of your `Gemfile`'s default group and what they depend on, at the versions in `Gemfile.lock`, and leaves [the other groups](docs/how-to/gem-sources.md#which-gems-ship) out. A gem from a gem server must have its checksum in `Gemfile.lock`, and a gem with a C extension is compiled against the runtime's Ruby, with your compiler. A build fails, and says what to change, when the app would fail on someone else's computer, such as when a gem's compiled file needs a library the platform doesn't provide. [Ship gems with C extensions](docs/how-to/native-gems.md) covers those gems on each system.

### Name and describe the app

`fledge.kdl` is an optional file in your project's folder, beside `Gemfile`, that says how the app presents itself. It is a [KDL 2](https://kdl.dev) document, one node to a line. The first app's `fledge.kdl` holds one node, `name`, and the program's file name and the app folder's name come from it. A windowed app needs an `identifier`, so its `fledge.kdl` can hold:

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
```
<!-- SPDX-SnippetEnd -->

fledge refuses a node it doesn't know, so a typo fails the build. [The `fledge.kdl` reference](docs/reference/fledge-kdl.md) lists every node: the app's icon, identifier, publisher, installers, the files it opens, what each system needs to know about its libraries, and the ignored files it ships.

### Make a windowed app

An app that opens windows, through a GUI toolkit's gem or a game library's, sets `kind windowed` and an `identifier` in `fledge.kdl`. Its build makes what each desktop expects: a Mac app bundle and disk image, a Windows program with no console and a setup program, and on Linux a desktop entry, with an AppImage when the project opts in. [Make a windowed app](docs/how-to/windowed-app.md) walks through it.

### Sign the app

On macOS, `fledge build --sign IDENTITY` signs the app with a codesign identity from your keychain, and `--notarize PROFILE` has Apple notarize it. `--provisioning-profile FILE` gives it a profile for Apple's services. For a Windows app, `--sign` on Windows takes a code-signing certificate's thumbprint, and `--sign-command`, on any computer, runs a command you give for each file, for a signing service or a hardware token. [Sign and notarize an app](docs/how-to/signing.md) covers both.

### Build for iPhone and Android

`fledge ios project` writes an Xcode project, and `fledge android project` writes a Gradle project, each holding the phone's runtime, your project, and your gems compiled for the phone. You build, sign, and submit the app with Xcode or Gradle. `fledge ios run` and `fledge android run` run a program, such as a test suite, inside the app on the Simulator or a device, and exit with its status. [Build for iPhone and Android](docs/how-to/phones.md) says what each phone needs.

### Release

Build on each platform you ship for, by hand or with a CI service that has runners of each, and hand people the archives and installers in `dist`. Fledge doesn't update an installed app or publish it to a store: a new version is a new build, and you submit an MSIX package, an Xcode archive, or an Android bundle to its store yourself.

## Documentation

[The documentation site](https://fledge.setdef.com/docs/) has these pages for `trunk` and, from the first release after 0.34.0, for the newest release of each minor version.

- [Tutorial](docs/tutorial.md): takes a two-line program to an app you can hand to someone, with a name, a gem, and an archive.
- [How-to guides](docs/how-to/README.md): one task each, such as installing Fledge, making a windowed app, shipping gems with C extensions, signing, building for phones, making an app smaller, and building without reaching GitHub.
- [Reference](docs/reference/README.md): every command, flag, and environment variable of `fledge` (as a [Usage](https://usage.jdx.dev) spec), every `fledge.kdl` node, the platforms, what a built app holds, under which licenses, and every difference from `ruby main.rb`.
- [How Fledge works](docs/explanation/how-fledge-works.md) and [Ruby on a phone](docs/explanation/phones.md): why an app is built the way it is.
- [Changelog](CHANGELOG.md): what changed in each release.

`fledge --help` prints the help for every command.

## Reporting problems

Ask questions and report bugs on [the Fledge forum](https://forum.setdef.com/c/fledge), with your Fledge version from `fledge --version`, the systems you built on and ran on, the project's `fledge.kdl`, the command you ran, and everything it printed. Report a security problem privately, as [the security policy](SECURITY.md) says.

## Contributing

[CONTRIBUTING.md](CONTRIBUTING.md) says how to set up a checkout, run the checks, and land a change.

## License

Fledge's code is under the [MIT License](LICENSE), copyright setdef, and its documentation under [CC BY 4.0](LICENSES/CC-BY-4.0.txt). The code of the apps you build with Fledge is yours, to license as you choose. Each app holds the runtime, whose parts come from other projects, under those projects' licenses, which are in the app's `notices` folder. [What ships inside an app](docs/reference/licensing.md) lists each part, its license, and where its source is. Read those licenses, and comply with them. The gems your app depends on are your choice, and their licenses are yours to comply with too.

## How this was made

I use four words for how code and prose comes to exist. Code or prose I wrote, I typed by hand, with nothing generated. Code or prose I wrought, an AI agent generated while I iterated with it, and I reviewed every change before committing it, so I own every diff. Code or prose I requested, an agent built with little or no review from me, but I take ownership of the outcome or product because I tested and iterated. Code or prose I rushed, an agent built with little or no feedback from me, and may or may not be useful (or safe).

Fledge's code, tests, and documentation, this README included, were requested. Agents built them from my goals and decisions, with little review of the diffs. In place of review, the project's rules require every change to pass its gates with zero errors and zero warnings: the unit and integration tests, RuboCop, Steep's type checks, RubyCritic, and `reuse lint`. They also require each desktop platform's built app to run on a fresh computer that has never had Ruby. [declare-ai.org](https://declare-ai.org/1.0.0/creative.html).
