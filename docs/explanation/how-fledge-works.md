# How Fledge works

You already know how a Ruby program runs on your computer: Ruby is installed, Bundler installs the gems `Gemfile.lock` locks, compiling any that need it, and `bundle exec ruby main.rb` starts the program with those gems set up. Each of those steps needs something the person you'd hand the program to doesn't have: a Ruby, a compiler, and the knowledge to use them. Fledge does those steps once, on your computer, and hands them the result.

## An app is a folder that runs as `bundle exec` does

An app Fledge builds is a folder with four things in it:

- **A runtime:** CRuby, the Ruby you run, built to work from any folder. A Ruby from a version manager or a package manager records the absolute paths it was built for, and links the libraries of the computer it was built on, so a copy of it breaks on another computer. A runtime records no paths, and includes the libraries Ruby needs, such as OpenSSL and libyaml.
- **Your project,** copied whole into the app's `app` folder, as it is on your computer.
- **Its gems,** those of the `Gemfile`'s default group and what they depend on, each the one `Gemfile.lock` locks, and unpacked as RubyGems unpacks it: a gem from a gem server checked against the lockfile's checksum, a gem from git taken at the commit the lockfile locks, and either one compiled for the runtime's Ruby when it has a C extension.
- **A launcher,** a C program named for your app. It is what a person runs: it starts the runtime's Ruby on your program, in the launcher's process, the way Ruby's `ruby` program does, and sets up the gems the way `bundle exec` does.

Nothing unpacks when the app starts, and nothing is installed: the app starts as `ruby` starts. Moving the folder, or running it from a USB stick, changes nothing.

## The program runs as it does under `ruby`

Fledge's promise is that your program behaves as it does under `ruby main.rb`, or `bundle exec`. The runtime is CRuby, with its whole standard library and every default and bundled gem; C extensions, YJIT on macOS, Linux, Windows, and Android, and Ruby's behavior are CRuby's. The launcher passes Ruby the same kind of command line `ruby` gets, sets up Bundler as `bundle exec` does, and puts the runtime's `bin` folder first on `PATH`, so a `ruby` your program starts is the runtime's.

That promise also covers the computer of the person who runs the app. A Ruby they have installed, a `RUBYOPT`, or a `GEM_HOME` in their environment, could otherwise change what your program loads. The launcher sets those variables aside before Ruby starts, and gives them back to your program's `ENV` afterwards, as `bundle exec` leaves them, so that a program your app starts sees the person's settings, and your app's gems never did.

### Where an app differs from `ruby main.rb`

A few differences stay, each because removing it would break the app where it runs. A person may start the app from any folder, so the launcher runs the program by its absolute path. The person's Ruby settings stay out of the app's boot, so `RUBYOPT` changes nothing there. And a phone forbids things a desktop allows, such as starting a program.

[Differences from `ruby main.rb`](../reference/differences.md) lists every difference your code can observe, on each platform, and what to do about each. Fledge's parity checks, which compare a program in a built app with the same program under Ruby on each platform, fail on any difference not on that list; [Parity](../contributors/design/parity.md) says how they work. Any other difference you find is a bug in Fledge: report it on [the Fledge forum](https://forum.setdef.com/c/fledge).

### What Fledge gives your program: nothing

Fledge adds no module, method, or helper for your program to call, on a desktop or a phone. If your program needs a window, a game loop, or a platform's widgets, that comes from your Ruby code or a gem, the same one you'd use under `ruby`. So the program you test with `ruby main.rb` is the program you ship, and a program built for Fledge runs without it.

## Which computer builds an app

`fledge build` builds for the computer it runs on, which suits you while you write an app, since you can run the result at once. To ship the app for other platforms too, you might expect to need a computer of each. You rarely do, because most of an app is files that any computer can copy into place: a runtime that Fledge built for the platform, your project, and the gems written in Ruby. `fledge build --target` lays them out for another platform. What it can't copy is what takes a platform's tools:

- **Compiling.** A C extension is machine code for one system and processor, so a gem that you compiled for your computer is of no use on another platform. A compiler doesn't have to run where its code will, though. fledge downloads one that runs on macOS, Windows, and Linux and [compiles for Windows and Linux](../how-to/native-gems.md#compile-for-another-platform). It can't compile for macOS, since Apple's SDK may run only on a Mac. So a Mac app's gems are [compiled on a Mac once](../how-to/compile-once-on-a-mac.md) and kept in the project, and any computer builds the app from then on.
- **Signing.** Apple's tools sign an app with your identity and have it notarized, and they run on a Mac alone. Elsewhere, fledge signs a windowed Mac app ad hoc with [rcodesign](https://github.com/indygreg/apple-platform-rs), so it runs, but macOS warns the person who downloads it. A Windows app is signed with Microsoft's tool on Windows, or on any computer with a command of yours.
- **Some installers.** Only a Mac writes a disk image, for one.

An app holds the same files wherever it was built, but for [a few differences](../reference/platforms.md#how-an-app-built-elsewhere-differs). What another computer can't do is run it. fledge checks that each compiled file can load on the app's platform, and only running the app there shows that it works, so try each app on its own system before you hand it out. [Build your app for every platform](../how-to/every-platform.md) shows how to choose the computers, and how to build on them.

A phone is the exception, because it builds nothing itself: Fledge writes the phone's project on a desktop, and Xcode or Gradle builds the app there.

The computer that builds doesn't have to be a developer's. An app can have Fledge in it and build others for the people who use it, as a game engine does: see [Apps that build other apps](apps-that-build-apps.md).

## Runtimes come from Fledge's release

Fledge's CI builds each platform's runtime, holds what Fledge builds in it to Outfit's licensing rulings, and publishes it with each release. A runtime's Ruby is the one [Outfit](https://github.com/outfit-rb) builds, which CI takes by its SHA-256, adds Fledge's launcher and tools to, and leaves to Outfit's license audit. `fledge build` downloads the one it needs once, checks its SHA-256, and caches it. So every app built with one version of Fledge holds the same runtime, byte for byte, and you need no toolchain to build a Ruby.

Fledge builds its runtimes to [Outfit's licensing rulings](../contributors/adr/111.md). An app on a default runtime holds only code under licenses that every app can ship with a notice. Code under a license that asks more of an app's developer, such as the LGPL, goes only in an app on an opt-in runtime, with its source in the runtime or published beside it. Such a library is either a file of its own, or linked into a program whose source Fledge puts in the app too. AppImage's runtime links libfuse; on ARM64 Linux, Fledge's own launcher and `bin/ruby` contain glibc's start code. Each app includes the runtime's notices.

Every platform has two runtimes. The default runtime is the one every project builds on. The opt-in runtime may add components under licenses that ask more of you than keeping notices, such as libxcrypt on Linux, which gives `String#crypt` more hash formats, and on ARM64 Linux it runs on older systems. A project builds on the opt-in runtime when its [`fledge.kdl`](../reference/fledge-kdl.md#opt-in-components) chooses `opt-in-components` in `accept-additional-license-obligations`, and a build then names each component whose license asks more of you. Your gems are yours to choose, and their licenses yours to comply with: Fledge judges no gem by its license, and [their notices](../how-to/gem-notices.md) are yours to include.

## Fledge checks before it ships

A build fails, with a message that says what to change, when the app would fail on someone else's computer:

- when `Gemfile.lock` doesn't match the `Gemfile`, lacks the checksum of a gem from a gem server, or locks no build of a gem for the platform;
- when a gem's compiled file needs a library that neither every computer of the platform, nor the runtime, nor the gem itself, nor [a gem it depends on](../how-to/native-gems.md#libraries-from-another-gem) provides, unless `fledge.kdl` says where it comes from;
- when a compiled file needs a newer macOS than the app's minimum;
- when the project's `fledge.kdl` holds a typo, or a value no system can take.

It warns when a gem's compiled file needs a newer glibc than the runtime's, since the app then runs only on newer Linux distributions.

## What Fledge doesn't do

- **Hide your code.** The app holds your project's Ruby files as they are; anyone can read them.
- **Make one file.** An app is a folder, packed as an archive; a windowed app gets installers too, and a project that opts in gets an AppImage, one file that runs the app.
- **Update an app.** A new version is a new build; how people get it is up to you or your installer's platform.
- **Publish to a store.** For the Microsoft Store, Fledge builds an MSIX package, which you submit. For an iPhone or Android app, it writes the Xcode or Gradle project, which you build, sign, and submit. It builds nothing for the Mac App Store.

## Where Fledge comes from

The design follows programs that ship a runtime beside the program they run: LÖVE's fused games, which join a game to LÖVE's executable so that a player never meets LÖVE or Lua; PyInstaller and Briefcase, which ship a Python program with a Python; and python-build-standalone, whose prebuilt, relocatable Pythons, pinned by hash, are what Fledge's runtimes are to Ruby.
