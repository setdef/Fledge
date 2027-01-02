<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: CC-BY-SA-4.0
-->

# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.37.13] - 2027-01-02

### Changed

- Outfit's rubies 1.7.0, from 1.6.0.

## [0.37.12] - 2027-01-02

### Changed

- PyPA's manylinux images 2027.01.01-2, from 2027.01.01-1.

## [0.37.11] - 2027-01-01

### Changed

- An app has each gem once, unpacked, without the `.gem` file that it came in, and you do nothing for it. For a console app with `nokogiri` and `rainbow` on macOS, the archive is 22.5 MB, from 33.7 MB. This matters to a program that reads `Gem::Specification#cache_file`, to somebody who runs `gem pristine` in an app with no network, or for a gem that no server has, and to a program that runs Bundler on a project with a `vendor/cache` ([The gems' `.gem` files](docs/reference/differences.md#the-gems-gem-files)). An app with `build-tools` keeps the files, for the apps that it makes.

## [0.37.10] - 2027-01-01

### Changed

- The script in [Build an app from another app](docs/how-to/build-from-an-app.md#build-a-game-from-inside-the-engine) works in a signed Mac app too. If your engine has the earlier script, replace it before you build the engine with `--sign`: Bundler would stop with `Bundler found mismatched checksums` once a person adds a gem.
- The Fledge in an app takes the app's `.gem` file of a gem when the project locks the SHA-256 that the app's `Gemfile.lock` has, though the file's own differs in a signed Mac app ([What a build takes from the app](docs/reference/fledge-kdl.md#what-a-build-takes-from-the-app)).
- Outfit's rubies 1.6.0, from 1.5.0.
- PyPA's manylinux images 2027.01.01-1, from 2026.12.31-1.

### Fixed

- The script in [Build an app from another app](docs/how-to/build-from-an-app.md#build-a-game-from-inside-the-engine) builds a game for an engine with a gem that depends on one that Ruby carries, as `irb` depends on `erb`. The first build stopped with `Missing gem file`, and each later one at an empty `CHECKSUMS` entry. It also locks the gems again after a run that failed, and keeps a platform that a person added to a game's `Gemfile.lock`, which it deleted. If your engine has the earlier script, replace it.
- When `fledge build` for a Mac refuses a library that the app would ship, it doesn't also tell you to remove an entry of `libraries` in `accept-additional-license-obligations`, and when `fledge android project` refuses a native library, it doesn't tell you to remove an entry of `host-libraries`. What you do about the refusal can change what the app needs. Once the app is accepted, an entry that nothing needs is refused, as before.
- `fledge build --sign` signs the compiled code in a Mac app's `.gem` files too, such as that of `nokogiri` and `sqlite3`. Apple looks inside those files, and refused an app for the code there, which the app's developer hadn't signed. Such a file has another SHA-256 than the published one ([The `.gem` files in a signed Mac app](docs/how-to/signing.md#the-gem-files-in-a-signed-mac-app)).
- `fledge build --sign` signs a bundle that a gem or your project has in it, such as a `.app` or a framework, after the code inside the bundle. Before, it could sign some of that code later, which broke the bundle's signature, or stop because the code wasn't signed yet.
- `fledge build --sign` gives a program for both Intel and Apple silicon a valid signature for each, such as that of `rb-fsevent`. When the program had an `Info.plist` embedded for Apple silicon, and a different one or none for Intel, the signature for Intel was invalid.
- `fledge build --sign` checks each signature that it makes in a Mac app. When one isn't valid, the build stops before it sends the app to Apple, and says which file it is and what you can do ([macOS: sign](docs/how-to/signing.md#macos-sign)).
- `fledge build --sign` warns when `codesign` refuses an app's bundle for a link that leads to nothing or out of the bundle, and says which link it is, and where it leads. macOS runs such an app, but Apple may refuse to notarize it ([macOS: sign](docs/how-to/signing.md#macos-sign)).
- When Apple refuses an app for code inside an archive that the app holds, such as a `.zip` in your project, `fledge build --notarize` says which archive, and how to sign the code in it. For the `.gem` file of one of the app's gems, where fledge signs the code, it says what you can do about the gem ([macOS: notarize](docs/how-to/signing.md#macos-notarize)).
- On a Windows computer without MSYS2, `fledge build` stops before it compiles anything or downloads a compiler, lists every gem of the app that has to be compiled, and says how to get MSYS2 and which packages to install. When a C compiler and `make` were on `PATH`, it said only that a gem's extension did not compile ([Windows without MSYS2](docs/how-to/native-gems.md#windows-without-msys2)).
- When a gem doesn't compile on a Windows computer with MSYS2, `fledge build` says which packages that the gem's gemspec asks for aren't installed, and the command that installs them. It no longer says to install MSYS2 when only the compiler or `make` is missing ([Compile from source](docs/how-to/native-gems.md#compile-from-source)).

## [0.37.9] - 2027-01-01

### Changed

- When `fledge build` for Windows warns of DLLs that an app's gems need, it says how to find out whether the gems load them themselves, as Ferro's do from `ferro-std` 0.1.2 on. If they do, you have nothing to do ([Find out whether the gems load their DLLs](docs/how-to/native-gems.md#find-out-whether-the-gems-load-their-dlls)).
- When `fledge build` refuses a gem for a library, and a gem it depends on has one with that file name that doesn't count, the message says which gem and file, why it doesn't count, and what would make it count ([Libraries from another gem](docs/how-to/native-gems.md#libraries-from-another-gem)).

### Fixed

- `fledge build` for Windows doesn't warn that a gem needs the extension of a gem it depends on, as `gtk3`'s extension needs `glib2.so`. Requiring that gem loads it.
- `fledge build` doesn't tell you to remove an entry of `system-libraries`, or of `libraries` in `accept-additional-license-obligations`, in a build that refuses a gem. The build of the gem that you put in its place can need that entry. Once every gem is accepted, `fledge build` refuses an entry that nothing needs, as before.
- When `fledge build` for Windows refuses a gem for a DLL of Microsoft's Visual C++ runtime or of GCC's, the message also says that the gem can depend on one that carries the DLL ([Libraries from another gem](docs/how-to/native-gems.md#libraries-from-another-gem)).
- On a Mac, `fledge build` takes an app with a file of 2 GiB or more, such as a video. It ended with a backtrace before.
- A Windows app that is too large for a setup program gets its archive, and every other file that the build writes. The build says that the app is too large and what to do, and exits with status 1. Before, it removed everything and printed an internal error of NSIS's compiler, or wrote a setup program that couldn't install the app. A setup program can hold 2,100,000,000 bytes of files ([installers](docs/reference/fledge-kdl.md#installers)).

## [0.37.8] - 2027-01-01

### Added

- `fledge build` warns when your app gets a gem that Fledge wrote for another app, such as `gem "fledge"` in the default group. Such a gem puts a whole app and a second Ruby in yours, and its library can't be required. The warning says what to do ([A gem that holds a whole app](docs/how-to/gem-sources.md#a-gem-that-holds-a-whole-app)).

### Changed

- When `fledge build` refuses a gem for a library that a gem it depends on could have provided, the message says so. If you forgot to declare that gem, list it in the refused gem's gemspec with `add_dependency` ([Libraries from another gem](docs/how-to/native-gems.md#libraries-from-another-gem)).

### Fixed

- One `fledge.kdl` builds an app for Linux with glibc and for Linux with musl when `system-libraries` lists a library that every Linux with glibc has, such as `libgcc_s.so.1` ([Linux with musl](docs/how-to/native-gems.md#linux-with-musl)). 0.37.7 refused the entry as unused in a build for glibc.

## [0.37.7] - 2027-01-01

### Fixed

- `fledge build` accepts a gem for Linux with musl whose compiled file needs a library that a gem it depends on carries, as it does for macOS and for Linux with glibc ([Libraries from another gem](docs/how-to/native-gems.md#libraries-from-another-gem)). An app with `ferro-kdl` 0.8.1 also has to list `libgcc_s.so.1` in `system-libraries` ([Linux with musl](docs/how-to/native-gems.md#linux-with-musl)).
- `fledge build` accepts a gem compiled for several Rubies on Windows when an extension for another Ruby needs that Ruby only through a DLL of the gem, and the gem has an extension of the same name that the app's Ruby can load. 0.37.6 refused such a gem.
- `fledge build` for Windows takes a DLL from elsewhere in a git or path gem's folder when the gem's extension needs it and the gem lists only a copy for another Ruby. 0.37.6 refused such a gem.
- `fledge build` refuses a gem that carries a program, such as an `.exe`, that needs a library that only a gem it depends on carries, since the program could not load it. 0.37.6 accepted such a gem.

## [0.37.6] - 2027-01-01

### Fixed

- `fledge build` accepts a gem for macOS, or for Linux with glibc, whose compiled file needs a library that a gem it depends on carries, as the gems that `ferro-kdl` 0.8.1 depends on do for one another ([Libraries from another gem](docs/how-to/native-gems.md#libraries-from-another-gem)). When `fledge.kdl` lists such a library in `system-libraries`, `fledge build` refuses the entry as unused: remove it.
- `fledge build` accepts a gem for Windows whose compiled file needs a DLL that a gem it depends on carries for the app's Ruby, and warns that the app stops unless the DLLs that such gems need are loaded before their extensions. The warning lists every one of them. An app with `ferro-kdl` 0.8.1 has to load them itself ([Windows: the DLLs that a gem's extension needs](docs/how-to/native-gems.md#windows-the-dlls-that-a-gems-extension-needs)).
- `fledge build` refuses a gem for Windows that has a DLL its extension needs only for another Ruby, since the app can't load it. The build accepted such a gem, and the app stopped when it required the gem.

## [0.37.5] - 2027-01-01

### Fixed

- `fledge build` no longer counts a library that a gem carries for iOS as one that a macOS app's files can load.

## [0.37.4] - 2026-12-31

### Changed

- Outfit's rubies 1.5.0, from 1.4.0.

## [0.37.3] - 2026-12-31

### Changed

- PyPA's manylinux images 2026.12.31-1, from 2026.12.26-1.

## [0.37.2] - 2026-12-30

### Changed

- Outfit's rubies 1.4.0, from 1.3.0.

## [0.37.1] - 2026-12-29

### Changed

- Outfit's rubies 1.3.0, from 1.2.0.

## [0.37.0] - 2026-12-29

### Added

- `gem install fledge` installs Fledge from [RubyGems.org](https://rubygems.org/gems/fledge), and a project can list `gem "fledge"` in the `development` group of its `Gemfile` and run `bundle exec fledge`. The gem holds the Fledge app, so it compiles nothing and doesn't bring any other gem ([Install it as a gem](docs/how-to/install-fledge.md#install-it-as-a-gem)).
- The Fledge in your app, which [`build-tools`](docs/reference/fledge-kdl.md#build-tools) puts there, uses your app's compiled gems when it builds another app with `fledge build`, so people can make apps with yours on a computer with no compiler. It takes each gem that would come out the same, and for any other it says what differs and compiles the gem. It also takes the gems from git that your app has at the locked commit, with no git or network, and, when the new project lists them in `accept-additional-license-obligations`, the macOS libraries and Microsoft DLLs that your app ships. Build your app again to have this ([What a build takes from the app](docs/reference/fledge-kdl.md#what-a-build-takes-from-the-app)).

### Changed

- Outfit's rubies 1.2.0, from 1.1.0, with YJIT and ZJIT built with Rust 1.101.0, from 1.100.1. An app's notices and SBOM list that release of Rust's standard library, and the copyright lines that it adds.
- When a checksum in `Gemfile.lock` is empty, `fledge build` gives the command that has Bundler write it, where it told you to write the SHA-256 by hand.

### Removed

- **Breaking:** `fledge build --from`. Build the new project with `fledge build`, run by the Fledge that [`build-tools`](docs/reference/fledge-kdl.md#build-tools) puts in your app, which takes your app's compiled gems ([Build an app from another app](docs/how-to/build-from-an-app.md)). Give the new project a `Gemfile` and `Gemfile.lock` for the gems it uses, and write in its `fledge.kdl` what `--from` took from your app: `system-libraries`, `system-typelibs`, `accept-additional-license-obligations`, `macos { minimum-version }`, and `ruby`. An app's `fledge.cfg` also lacks the comments that only `--from` read, on the opt-in runtime and on a ruby that the project chose.
- **Breaking:** [`build-tools`](docs/reference/fledge-kdl.md#build-tools) puts only Fledge in an app's `tools` folder, without the Windows launchers, NSIS, and the AppImage runtime, which `fledge build` takes from the runtime it downloads. If your app runs one of those from its `tools` folder, ship that file in your project.

## [0.36.0] - 2026-12-28

### Added

- Homebrew installs Fledge on macOS 26 or later on Apple silicon, and on x86-64 Linux with glibc 2.28 or later, with `brew install setdef/tap/fledge`, and Scoop installs it on x64 Windows, from [setdef's bucket](https://github.com/setdef/scoop-bucket). Each upgrades and removes it too ([Install Fledge](docs/how-to/install-fledge.md)).
- Each release has a gem of the Fledge app for each desktop platform beside its archive, and `SHA256SUMS` lists it. It runs on the Ruby that installs it, with the Ruby Fledge needs inside.
- A console app can have a `.deb`: write `installers deb` in `fledge.kdl`, and `sudo apt install` of the file puts the app's commands in `/usr/bin`, under the names that its other packages give them, and nothing else of the app's on `PATH`. The package of one command has the command's name, and of several the app's. The build asks for a description and a publisher, as for a gem, which `apt show` prints, with the license and homepage when you give them. A newer version upgrades the package when both have the same publisher, or a program of each has the same `identifier`. Installing it over any other package of its name stops, and says whose that one is and how to remove it, and `apt` refuses it too where another program has a command of its name ([A .deb of a console app](docs/reference/fledge-kdl.md#a-deb-of-a-console-app)).
- An app for Linux with glibc can have an `.rpm`, for Fedora, Red Hat Enterprise Linux 8 and later, and the systems built from them: write `installers rpm` in `fledge.kdl`, and any computer that builds the app writes it. `sudo dnf install` of the file installs what the app's `.deb` does, a console app's commands or a windowed app's menu entry, with the libraries that `system-libraries` lists. A console app's `.rpm` upgrades the one that is there, and stops, as its `.deb` does. A new setting, `rpm-depends` in the `linux` node, lists more packages by Fedora's names. The package isn't signed ([The .rpm](docs/reference/fledge-kdl.md#the-rpm)).
- With `rubygems` in `fledge.kdl`, each build also writes a gem for the computers that your app has no build for, such as `alibi-1.2.3.gem`. Push it once, after every platform's gem. A project can then have your app in its `Gemfile` and lock the platform `ruby`, as a phone app does, or a platform that you have no build for. On such a computer, `gem install` and `bundle install` stop, and say how to list the platforms you have builds for ([Publish to RubyGems.org](docs/how-to/packages.md#publish-to-rubygemsorg)).
- People can install your console app with one line, such as `curl -fsSL https://github.com/example/alibi/releases/latest/download/install.sh | sh`. Write `install-scripts { platforms arm64-darwin x86_64-linux x64-mingw-ucrt }` in `fledge.kdl`, with every platform you publish, and each build writes `install.sh`, for macOS and Linux, and `install.ps1`, for Windows, to upload with a release on GitHub. They install the newest release or the one a person asks for, check it against its checksum, and need no administrator. Running the line again upgrades the app ([Let people install your app with one line](docs/how-to/install-scripts.md)).

### Changed

- **Breaking:** when the command of a gem, an npm package, or a wheel can't start your app, it exits with 127 if the app or its platform's package isn't there, and else with 126, and says what to do, but for the cases that the reference lists, such as an npm package's command on some versions of Node. The npm command exited with 1, which your app can use for a result of its own, and the gem's command and, on Windows, the wheel's printed a backtrace and exited with 1. If a script takes status 1 from one of these commands to mean that your app didn't start, have it look for 126 and 127 instead ([When a command can't start the app](docs/reference/fledge-kdl.md#when-a-command-cant-start-the-app)).
- squashfuse 0.6.6, from 0.6.5.

### Fixed

- Every path in Fledge's archives for Windows has at most 137 characters, where the longest had 173. So you can unpack, move, and delete Fledge with long paths turned off, as a new Windows has them, in a folder whose path has up to 121 characters.
- A gem with an extension compiles when its `extconf.rb` requires another gem that your `Gemfile` takes from git or from a folder, inside your project or outside it, for desktops and for phones. `fledge build` stopped with `cannot load such file`, because it left that other gem out of what it compiles with.
- What `fledge build` says when it can't use a project's `Gemfile` and lockfile gives their paths. When the two disagreed, it told you to commit the `Gemfile.lock` inside Fledge's folder.
- On Linux with glibc, a RubyGems older than 3.3.21 no longer installs your app's musl gem, whose app can't run there, as the RubyGems of Ubuntu 22.04, Debian 12, and AlmaLinux 9 did with `gem install`. The gems that `fledge build` writes for musl require RubyGems 3.3.21 or later. On glibc, `gem install` works with RubyGems 3.2.3 or later, and a project with your gem in its `Gemfile` needs 3.3.21 or later on every computer that runs Bundler in it. A gem that you pushed keeps what it was pushed with, so publish the next version ([With an older RubyGems on Linux](docs/how-to/packages.md#with-an-older-rubygems-on-linux)).
- On a computer with no git, you can build a project that has no `.git` and no `.gitignore` of its own as often as you like. A build stopped with `fledge could not run git` when the only `.gitignore` files were gems', such as `mini_portile2`'s, in `vendor/bundle` or in an app that an earlier build had left in your project.
- The gems that `fledge build` writes for macOS, Windows, and Linux with musl give their platform without `-gnu` after it, such as `arm64-darwin`, so `gem install` works on one in the folder that holds it ([Publish your app to package registries](docs/how-to/packages.md)). RubyGems.org takes a pushed gem's platform from the one written in it, `-gnu` included, so build again a gem that you haven't pushed.

## [0.35.0] - 2026-12-27

### Added

- A project can choose which release of [Outfit](https://github.com/outfit-rb)'s rubies its apps are built on, such as one with a fix, an older one, or a build of Ruby's master: write `ruby "outfit-rb/builds" release="1.0.2"` in `fledge.kdl`. The choice holds for every platform until you change it. Fledge's CI doesn't test such a ruby with your Fledge, and each build says so ([`ruby`](docs/reference/fledge-kdl.md#ruby)).
- A Mac app can need a newer macOS than Fledge's runtime does, for a gem or a library that uses what only that macOS has: write `macos { minimum-version "27.0" }` in `fledge.kdl`. Gems compile for that version, `fledge build` takes a compiled file that needs up to it, and on an older Mac macOS or the app says that it needs a newer one ([`macos`](docs/reference/fledge-kdl.md#macos)).
- A windowed Mac app can have keys of its own in its `Info.plist`, such as the sentence that macOS shows when the app asks for the microphone: write `macos { info-plist "Info.plist" }` in `fledge.kdl`, with the path of a property list in your project ([Info.plist keys](docs/reference/fledge-kdl.md#infoplist-keys)).
- A Mac app can have entitlements of its own, such as the App Sandbox's: write `macos { entitlements "app.entitlements" }` in `fledge.kdl`, with the path of a property list in your project, and `fledge build --sign` signs the app's program with them. For an entitlement that Apple allows only with a provisioning profile, such as the one for push notifications, give the build the profile with `--provisioning-profile FILE`, and it is in the app before the app is signed. The same file can turn off either of the two entitlements that Fledge gives every signed Mac app ([Give the app entitlements](docs/how-to/signing.md#macos-give-the-app-entitlements)).
- `fledge build --target` compiles gems for Linux, with glibc or musl on x86-64 or ARM64, on Windows too ([Compile for another platform](docs/how-to/native-gems.md#compile-for-another-platform)).

### Fixed

- A gem with a Rust extension compiles with `--target`, and for iOS and Android, whatever procedural macros its crates have. `fledge build --target` for Linux with musl refused such a gem on Linux with glibc, because of a macro that Cargo had compiled for your computer, and so did a phone's build when the gem's Rakefile runs Cargo. An app no longer gets the macros and build scripts that Cargo compiles to run during the build ([Gems written in Rust](docs/how-to/native-gems.md#gems-written-in-rust)).
- An app for Linux with musl needs musl 1.2.5 or later, which Alpine 3.20 has, on x86-64 and ARM64, as an app built with 0.34.0 does. On Alpine 3.19 and older it stops with `statx: symbol not found` ([Platforms](docs/reference/platforms.md#the-oldest-linux-an-app-runs-on)).
- `fledge build` stops when a gem brings a Mac app a compiled file or library that needs a newer macOS than the app does. Such a build used to pass, and the app could fail on an older Mac that it said it supports. If your build stops, its message names the file and the macOS that the file needs. Then do one of these: have the app need that macOS too, with [`minimum-version`](docs/reference/fledge-kdl.md#macos) in `fledge.kdl`; lock a version of the gem that runs on the older macOS; or have Bundler compile the gem from its source, where a gem published compiled brought the file.
- An app's notices list the copyright lines in the source of Ruby, of its bundled gems, and of the libraries compiled into the ruby, such as OpenSSL, libffi, and Rust's standard library, each under its license, where an app built with 0.34.0 lacks some of them. The notices and the SBOM give each component the licenses that its source files give, such as `dtoa` for bigdecimal and `Zlib` for nkf, and on Windows they list the runtime code of the compiler that built the ruby. Apps get this from [Outfit](https://github.com/outfit-rb/builds)'s rubies 1.0.1, from 1.0.0: build again an app that you hand to others.
- A gem that builds a C library with `mini_portile2` gets a compiler for the iOS Simulator whose target the library's `configure` script accepts, `arm64-apple-darwin`, as a Mac's compiler has. The script refused `arm64-apple-ios15.0-simulator`, so the gem's build stopped.
- mkmf's `egrep_cpp` works in a gem's `extconf.rb` that compiles for iOS or Android. It started the C preprocessor by its path on the computer that built the runtime, and found nothing on yours.
- A gem's build for iOS or Android can run `pkg-config` on a library that it built, as `sqlite3`'s does, and still finds none of your computer's libraries with it. The build stopped before, asking for `pkg-config`.
- An iPhone, iPad, or Android app can have the `sqlite3` gem, which compiles for both phones with nothing to set. The app gets the gem's SQLite, not the phone's ([A gem that builds a C library](docs/how-to/phones.md#a-gem-that-builds-a-c-library)).

### Changed

- **Breaking:** while a gem compiles for iOS, Android, or with `--target`, `RUBY_PLATFORM` and `Ruby::PLATFORM` are the platform that it compiles for, where they were your computer's, and `CROSS_COMPILING` is your computer's ([What a gem's build reads of the platform](docs/how-to/native-gems.md#what-a-gems-build-reads-of-the-platform)). A gem that chose its sources or flags by them now compiles as it does on that platform. If your gem read `RUBY_PLATFORM` to learn which computer builds it, such as to choose how to start a program, read `CROSS_COMPILING || RUBY_PLATFORM` instead. A gem that reads `RbConfig::CONFIG["arch"]` for the platform it compiles for still can.
- **Breaking:** run `fledge ios vendor` on a Mac again if your project keeps an iOS app's compiled gems in `vendor/fledge`. fledge compiles each of them again on a Mac, and on Linux or Windows stops until you do.
- If your gem's `extconf.rb` looks for `-target arm64-apple-ios` in `RbConfig::CONFIG["CC"]` to learn that it compiles for iOS, have it ask the compiler for Apple's macros instead, `TARGET_OS_IOS` and `TARGET_OS_SIMULATOR` ([A gem that needs to know the phone](docs/how-to/phones.md#a-gem-that-needs-to-know-the-phone)). The compiler's target is `arm64-apple-darwin`, as on a Mac.
- When a gem doesn't compile for iOS because it calls a function that iOS doesn't have, such as `system()`, fledge names the function and says what you can do ([A gem that calls what iOS doesn't have](docs/how-to/phones.md#a-gem-that-calls-what-ios-doesnt-have)).
- Outfit's rubies 1.1.0, from 1.0.1.

## [0.34.0] - 2026-12-26

### Added

- `fledge build --target x64-mingw-ucrt` and `--target aarch64-mingw-ucrt` write a windowed app's setup program on macOS and Linux, and on Windows for the other processor. It is the setup program that a build on Windows writes, and `--sign-command` signs it. On macOS and Linux, fledge downloads NSIS's compiler from Fledge's release the first time (less than 2 MB). For a computer that can't reach GitHub, [add that file](docs/how-to/runtimes.md#makensis-for-a-windows-app) to your folder or mirror of runtimes. The build says when the setup program isn't signed, and what a person who downloads it then sees ([Build for another platform](docs/reference/platforms.md#build-for-another-platform)).
- `fledge build --target` compiles gems for Windows on x64 and ARM64, and for Linux with glibc or musl, on macOS and on Linux with glibc 2.34 or later, and on Windows for the other Windows processor: C and C++ extensions, the C libraries that gems such as `nokogiri` and `sqlite3` build, and, with Rust's standard library for the platform, Rust extensions. The first such build downloads the compiler, [llvm-mingw](https://github.com/mstorsjo/llvm-mingw) (78 to 191 MB), and for Linux the C and C++ libraries of Debian (9 to 11 MB) or for musl (79 to 86 MB), and checks each by SHA-256. A gem compiled this way for Linux with glibc runs on glibc 2.28 and later ([Compile for another platform](docs/how-to/native-gems.md#compile-for-another-platform)).
- `fledge build --target` writes a Windows app's MSIX package on macOS, on Linux, and on Windows for the other processor, when `installers` asks for one, and `--sign-command` signs it. The build says when the package isn't signed, and how Windows then installs it ([Build for another platform](docs/reference/platforms.md#build-for-another-platform)).
- `fledge build --target` writes a Linux app's AppImage on macOS, and on Linux for another processor or C library, with the `mksquashfs` that you install ([An AppImage built on macOS or another Linux](docs/reference/platforms.md#an-appimage-built-on-macos-or-another-linux)).
- `fledge build --target` writes a Linux app's `.deb` on macOS, Windows, and another Linux, when `installers` asks for one ([Build for another platform](docs/reference/platforms.md#build-for-another-platform)).
- `--sign-command` and `FLEDGE_SIGN_COMMAND` sign a Windows app built on macOS or Linux with `--target`, with a command for `sh`, which gets each file's path whole, whatever characters are in its name ([Sign with your own command](docs/how-to/signing.md#windows-apps-sign-with-your-own-command)).
- On Windows, `RubyVM::YJIT.enable` turns on YJIT, as on macOS and Linux.
- `fledge build --target arm64-darwin` builds a Mac app on Linux and on Windows, when each gem is Ruby alone or has a build locked for that platform. A windowed app there is sealed ad hoc with [rcodesign](https://github.com/indygreg/apple-platform-rs), which fledge downloads the first time (about 11 MB) and checks by SHA-256. For a computer that can't reach GitHub, add rcodesign to your folder or mirror of runtimes, and on Windows, install Microsoft's Visual C++ Redistributable for x64 where it is missing. Nothing there signs the app with your identity or notarizes it, and the build says what a person who downloads it sees ([Build for another platform](docs/reference/platforms.md#build-for-another-platform)).
- `fledge build --target` builds on Windows too: for the other Windows processor, where `--sign` and `--sign-command` sign the app, for Linux, and for a Mac app. A macOS or Linux app built on Windows takes which of your files are executable or symbolic links from git, and Windows writes no packages for one.
- `fledge vendor` compiles a Mac app's gems on a Mac, and `fledge ios vendor` those of an iPhone and iPad app, and keep the results in the project, in `vendor/fledge`. `fledge build --target arm64-darwin` and `fledge ios project` then use them on Linux and Windows, until a gem or Ruby changes ([Compile a Mac or iOS app's gems once](docs/how-to/compile-once-on-a-mac.md)).
- `fledge ios project` runs on Linux and Windows, for an app whose gems have no extension to compile and whose host has no `project.yml`, and says to copy the folder to a Mac and open its `.xcodeproj` there ([Write the iOS project on Linux or Windows](docs/how-to/phones.md#write-the-ios-project-on-linux-or-windows)).
- `fledge ios project` refuses an app with two files or folders whose names differ only in case, or in the form of their Unicode, since a Mac's usual disk keeps one of them.

### Fixed

- A Windows app gets its setup program when the path of its project, or of the folder it is built in, has a `$` in it. The build failed before.
- A Windows app built twice from the same files gets the same unsigned setup program, byte for byte. Each file that it installs is dated when it is installed, where it had the time of the build.
- `fledge build --sign-command` refuses a file whose path holds a `%` on Windows, which `cmd.exe` expanded, and a command with `%1` inside a longer quoted string, such as `cmd /c "sign.cmd %1"`, where a `&` in a file's name could run as a command.
- A Windows app's setup program and MSIX package take their version numbers as its program does, from the numbers the version begins with: `3.4rc1` is 3.4.0.0 in them, where it was 3.0.0.0, and `2.10.3-beta.1` is 2.10.3.0, where it was 2.10.0.0.
- An app no longer holds what a gem's build left of a `.dSYM` folder of debug symbols, as an iOS app did of each extension an `extconf.rb` builds.
- A Mac or iOS app no longer holds the paths of your home folder, your project, or the build's temporary folder in the files that a gem's build wrote, as every app with a Rust extension did: underscores take their place ([What a gem's build writes for itself](docs/reference/differences.md#what-a-gems-build-writes-for-itself)).
- Xcode signs an iOS app again when what its build put in the app changed. A build after a change to your program or your gems could keep the signature of the build before, which `codesign --verify` refuses.
- `fledge ios run` returns the program's status for an app whose name has a letter outside ASCII, such as `é`, where it said the app ended without one, since Xcode writes such a letter as a letter and its mark.
- **Security:** a build writes and deletes only in its own folders, whatever a gem or a phone's host holds. A gem from git or from a folder could have a build write over a gemspec elsewhere on the computer, through a symbolic link, and a gem's name in `Gemfile.lock` or in a `.gem` file could be a path to another folder. A host's symbolic link could have `fledge ios project` and `fledge android project` write, and delete an icon, where it leads. fledge refuses such a name, such a host, and a gem whose extension is outside it, where a link leads.

### Changed

- fledge writes an MSIX package itself on Windows too, so a build no longer needs the Windows SDK's `makeappx`, and the same app makes the same bytes on every computer. Each entry of the package is dated by `SOURCE_DATE_EPOCH`, or October 26, 1985 when that is unset.
- **Breaking:** `fledge build --target` stops before it starts when `installers` lists an installer of the app's platform that this computer can't write, and says where to build it, where it wrote the app without that installer. A default installer is still left out, and the build says so.
- `fledge build` names the gems it compiles, with the platform.
- An AppImage leaves out the extended attributes that the files have on the computer that builds it.
- fledge writes a `.deb` itself, so a build no longer needs `dpkg-deb` or `gzip`, and the same app makes the same bytes on every computer. The package is compressed with gzip, and each installed file is dated by `SOURCE_DATE_EPOCH`, or October 26, 1985 when that is unset. On a computer with no `dpkg-shlibdeps`, the build writes the `.deb` and names the `system-libraries` whose packages to list in `deb-depends`, where it failed.
- An app no longer holds the project's `vendor/fledge` folder, where `fledge vendor` keeps compiled gems. Move your files out of a folder of that name.
- `fledge build` reads the gems' macOS compiled files itself, as it reads their Linux and Windows ones, and names one that is damaged. It changes and signs them itself too, so a build on a Mac no longer runs `install_name_tool`, `lipo`, or `plutil`.
- `fledge ios project` writes the Xcode project itself, so XcodeGen is needed only for an app whose host has a `project.yml`. A project written without one holds no `project.yml` or `fledge-spec.yml`, and builds with Xcode 16 or later ([ios](docs/reference/fledge-kdl.md#ios)).
- **Breaking:** Outfit's rubies 1.0.0, from 0.5.0. Apps run on Ruby 4.1.0, from 4.1.0-preview2, with Bundler 4.1.4, from 4.1.1. A project locked for the preview needs these changes: in a `Gemfile` whose `ruby` asks for `4.1.0.preview2`, ask for `4.1.0`. If `Gemfile.lock` lists `stringio (3.2.1.dev)` or `strscan (3.1.9.dev)`, which no gem server has, run `fledge bundle update` with the names of those it lists, such as `fledge bundle update stringio strscan`. If `fledge build` says that `Gemfile.lock` has no checksum for Bundler 4.1.1, run `fledge bundle install`.
- **Breaking:** On Windows and Android, `String#crypt` raises `NotImplementedError`, as Ruby's does there, where the preview's computed a traditional DES hash. An app that calls it has to hash another way, such as with a gem.
- **Breaking:** On Linux with glibc, the default runtime's `String#crypt` computes extended DES, MD5, bcrypt, SHA-256, and SHA-512 hashes, and raises `Errno::EINVAL` for a salt of another method, such as yescrypt's `$y$`. The preview's computed a traditional DES hash for each of those salts. Such a hash begins with `$`, and `crypt` raises `Errno::EINVAL` when given it as a salt, on both runtimes, so a user whose stored password hash is one of these has to set a new password ([opt-in components](docs/reference/fledge-kdl.md#opt-in-components)).
- On macOS, iOS, and Linux, Ruby warns, where deprecation warnings are on, that `String#crypt` is deprecated. Ruby 4.2 removes the method.
- **Breaking:** On ARM64 Linux, the default runtime's `File.lchmod` raises `NotImplementedError`, as on x86-64 Linux.
- PyPA's manylinux images 2026.12.26-1, from 2026.12.24-1.

## [0.33.0] - 2026-12-25

### Added

- `fledge build --target PLATFORM` builds a Windows or Linux app on macOS or Linux, when each of its gems is Ruby alone or has a build locked for that platform. It writes the app's folder, its archive, and its packages, and no installer ([Build for Windows or Linux on macOS or Linux](docs/reference/platforms.md#build-for-windows-or-linux-on-macos-or-linux)).

### Changed

- **Breaking:** an iOS project compiles Fledge's C itself, from `FledgeRuby/`, into its framework `FledgeRuby`, in place of `FledgeRuby.xcframework`, and a build phase makes the frameworks of Ruby's and your gems' libraries while Xcode builds, from `OutfittedRuby.xcframework` and `Libraries/`, in place of XCFrameworks in `Frameworks/`. `@import FledgeRuby` and `fledge_ruby_run_app` work as before, `FledgeRuby.framework` takes your app's version as its bundle version, and the first build in Xcode takes the time the frameworks take to make, where `fledge ios project` took it; a later one makes again only what changed. A host that lists `FledgeRuby.xcframework` in its `project.yml` has to change, and fledge refuses it until it does: one that includes `fledge-spec.yml` writes `- target: FledgeRuby` in place of `- framework: FledgeRuby.xcframework`, or takes the line out of the app's target, and one that is a copy of fledge's template replaces it with a `project.yml` that has `include: [fledge-spec.yml]` and only what the host adds. Other hosts need no change ([ios](docs/reference/fledge-kdl.md#ios)).
- `fledge build` reads the gems' Linux compiled files itself, so a build on Linux no longer needs `objdump` from binutils.
- PyPA's manylinux images 2026.12.24-1, from 2026.12.19-1.
- **Breaking:** A release publishes a kit for each runtime, `fledge-kit-VERSION-PLATFORM.tar.gz` (with `-optin` for an opt-in runtime), in place of `fledge-runtime-VERSION-PLATFORM.tar.gz`. A kit holds what Fledge adds to the ruby [Outfit](https://github.com/outfit-rb/builds) builds, and `fledge build` downloads that ruby from Outfit's GitHub release, `github.com/outfit-rb/builds`, beside the kit from Fledge's. A developer who moves to a Fledge on the same ruby doesn't download the ruby again. If you keep a folder for `FLEDGE_RUNTIME_DIR`, or a mirror for `FLEDGE_RUNTIME_MIRROR`, put the kit and the archive of Outfit's that it names there, and keep a folder for each version of Fledge, since two versions can need different archives of one name. Versions of Fledge can no longer share such a folder ([Build without reaching GitHub](docs/how-to/runtimes.md)). The SBOM, `NOTICES`, and source bundle of each runtime keep their names.

### Fixed

- `fledge build` stops, naming the file, at a gem's Windows or Linux compiled file that is damaged, where it could pass over one that it couldn't read.
- `fledge build` names every gem that `Gemfile.lock` locks no build of for the app's platform, where it named one and stopped.
- The files of a gem from git ship with LF line endings, unless the gem's `.gitattributes` asks for others, whatever your git settings say. Git for Windows converts text files to CRLF by default, so an app built on Windows shipped other bytes than the same app built elsewhere.
- On x64 Windows, `fledge android project` compiles gems' extensions when the Android NDK, the project, the output folder, or the temporary folder has a space in its path, where the compilers stopped, as it does on macOS and Linux. It needs no administrator rights, builds in a folder that only you can use, and refuses the build, naming the folder to move, when it can't make one.
- `fledge ios project` and `fledge android project` give the programs a gem's build runs a temporary folder with no space in its path, so a build that writes that path unquoted works where your temporary folder has one.
- An iOS app loads the framework of a static library that a gem's extension links, such as `libmy_lib.a`, when the library's name has an underscore or another character a framework's name can't hold.
- The source bundle a release publishes beside ARM64 Linux's opt-in runtime holds glibc's source, whose start code is in that runtime's launcher and `bin/ruby`. Every source bundle keeps its folders under `sources/`, and glibc's under `outfit/sources/`, as the runtime keeps them in `notices/`, so that a path in a `BUILD.txt` leads to the same file in both. Its `README.txt` says where the source is that it doesn't hold, such as GNU MP's: in the runtime's `notices/outfit/sources/`, and in a file of Outfit's release.

## [0.32.0] - 2026-12-24

### Added

- On x64 Windows, `fledge android project` compiles gems' C, C++, and Rust extensions with the Android NDK, where it refused them. You don't need MSYS2, but a build that runs a shell, as a Rust extension's does, needs Git for Windows or MSYS2 ([Gems with extensions](docs/how-to/phones.md#gems-with-extensions)).
- `fledge bundle` runs the Bundler of the `fledge` app on its Ruby, so a computer with no Ruby can lock and install a project's gems, as with `fledge bundle lock`. The gems it installs go into fledge's cache, never into the app, and `fledge build`'s messages say `fledge bundle` where they said `bundle` or `gem` ([Run Bundler with fledge](docs/how-to/gem-sources.md#run-bundler-with-fledge)).
- `fledge build` writes a console app as a gem for RubyGems, for the platform it builds on, when `fledge.kdl` has `packages { rubygems "NAME" }`: `gem install` gives a command that runs the app, with nothing to compile ([Publish your app to package registries](docs/how-to/packages.md)).
- `fledge build` writes a console app as packages for npm too, when `fledge.kdl` has `packages { npm "NAME" { platforms ... } }`: `npm`, `npx`, pnpm, and Yarn run the app, with nothing to compile, no install script, and no Ruby ([Publish to npm](docs/how-to/packages.md#publish-to-npm)).
- `fledge build` writes a console app as a wheel for PyPI too, when `fledge.kdl` has `packages { pypi "NAME" }`: `pip`, `pipx`, and `uv` install a command that runs the app, with nothing to compile and no Ruby ([Publish to PyPI](docs/how-to/packages.md#publish-to-pypi)).
- `fledge.kdl` takes `license`, an SPDX expression, and `links { source changelog issues }` ([license and links](docs/reference/fledge-kdl.md#links)). A build warns of an identifier in `license` that RubyGems' list of SPDX identifiers lacks.
- `fledge help`, and `fledge help` with a command's name, such as `fledge help ios run`, print that command's help.
- `fledge build --from` takes the folder that holds an app's `app` folder on macOS too, `Contents/Resources` in a windowed app's `.app`, so a program can find the app it runs in from its own path on every system.
- An app whose `fledge.kdl` sets `build-tools #true` holds Fledge in its `tools` folder, on the app's Ruby, and builds new apps from itself with `tools/fledge/fledge build --from`, on a computer with no Ruby ([From inside an app](docs/how-to/build-from-an-app.md#from-inside-an-app-on-a-computer-with-no-ruby)).

### Changed

- `fledge android project` unpacks the Android runtime's AAR itself, so compiling a gem's extension no longer needs `unzip`.
- `fledge build` writes a Windows program's icon and version information itself, where it ran rcedit, so Windows runtimes, and the `tools` folder of an app that sets `build-tools`, no longer hold `rcedit.exe` ([the `build-tools` key](docs/reference/fledge-kdl.md#build-tools)).
- When a gem's extension doesn't compile and your computer has no C compiler or no `make`, `fledge build` ends by saying so, with what to install on your system.
- When a gem doesn't compile, or its compiled file is refused, and Fledge's Ruby carries that gem at another version than `Gemfile.lock` locks, as it can with `fiddle`, the message says so first, with the command that locks the carried one.
- Each command of `fledge` has a help page, where every `--help` printed one page for all of them. `-h`, and `fledge` with no arguments, print a short page, and `--help` the full one.
- A usage error prints the usage of the command it's about, and says to run that command with `--help`.
- `description` and `homepage` come from the gemspec, as `license` and `links` do, when `fledge.kdl` has none, so a `.deb`, a desktop entry, a setup program, and Windows' file details show what the gemspec says where they showed nothing.
- Outfit's rubies 0.5.0, from 0.3.2. If your project chooses [`opt-in-components`](docs/reference/fledge-kdl.md#opt-in-components), its app now holds GMP 6.3.0, on every platform, iOS and Android included. GMP does Ruby's arithmetic on large `Integer`s and is under LGPL-3.0-or-later or GPL-2.0-or-later. The app holds its license texts and source in `notices/outfit/`: read the license, and comply with it. [What ships inside an app](docs/reference/licensing.md#components-that-only-an-opt-in-runtime-contains) lists GMP's files on each platform.
- On Windows, `rb_len_t`, the C type that Ruby 4.1 gives the lengths and indices of a `String` or an `Array`, is 8 bytes in an app's Ruby, as in RubyInstaller's, where it was 4. `fledge build` compiles your gems for it. If a gem's C passes a `long *` where Ruby's headers take an `rb_len_t *`, as `rb_range_beg_len` does, GCC 14 or later and Clang 22 or later refuse it, and an earlier compiler only warns, though Ruby then writes past the variable: declare the variable as `rb_len_t`. If you ship a gem that holds a file you compiled with an earlier `fledge`'s Ruby, compile it again, since Ruby loads it with no error and it reads wrong lengths.
- **Breaking:** an app gets the gems of your `Gemfile`'s default group and what they depend on, as `gem install` would give your gem's users, where it got every group `bundle exec` sets up. Development, test, and every other group stay out, and `fledge build`, `fledge ios project`, and `fledge android project` say which. A program or test that needs a gem of one raises `LoadError` in the app. To keep a group in, run `fledge bundle config set --local with GROUP`, or set `BUNDLE_WITH=GROUP` for one build ([Which gems ship](docs/how-to/gem-sources.md#which-gems-ship)).
- `fledge build --from` refuses an app whose `notices` folder is gone, unless the project chooses `opt-in-components`, since that folder says what the app's runtime holds. Build from an app that keeps it.

### Removed

- **Breaking:** Android apps no longer run on Android 8.0 to 13 (API levels 26 to 33). An app that `fledge android project` writes needs Android 14 (API 34) or later, as [Outfit's rubies](https://github.com/outfit-rb/builds/releases/tag/v0.4.0) do from 0.4.0 on, and Android doesn't install it on an older system. If your host's `build.gradle` sets a `minSdk` below 34, take that line out or raise it, since Gradle refuses to build the app ([Phones](docs/reference/platforms.md#phones)). A gem's compiled files may now link the libraries that Android gave apps after API 26: `libamidi`, `libbinder_ndk`, `libicu`, `libnativehelper`, and `libneuralnetworks`.
- **Breaking:** Fledge is installed only as the `fledge` app that each release publishes. A project no longer keeps Fledge in its `Gemfile`, as `gem "fledge", github: "setdef/Fledge", tag: "vX.Y.Z"`, and the pages stop telling a developer to. To move a project that does, take the line out of its `Gemfile`, install the app of that release or a newer one (0.30.3 is the first with an app), run `fledge bundle lock`, and run `fledge build` where you ran `bundle exec fledge build` ([Move a project from the gem](docs/how-to/install-fledge.md#move-a-project-from-the-gem)).
- **Breaking:** a tool that had Fledge build apps for it, with Fledge in a `Gemfile` it wrote, downloads the `fledge` app of the release it pins, checks it against that release's `SHA256SUMS`, and runs its `fledge` ([Build apps from your own tool](docs/how-to/build-apps-from-your-own-tool.md)). A `Gemfile` with Fledge in it now takes Rust and libclang to install, to compile Fledge's KDL and command-line readers.
- **Breaking:** an app that builds apps from itself no longer carries Fledge in its `Gemfile`. Take `gem "fledge"` out of the app's `Gemfile`, run `fledge bundle lock`, keep `build-tools #true` in its `fledge.kdl`, build it with the `fledge` app, and have it run `tools/fledge/fledge` (`tools\fledge\fledge.exe` on Windows) with `build --from` where it ran Fledge's gems ([From inside an app](docs/how-to/build-from-an-app.md#from-inside-an-app-on-a-computer-with-no-ruby)). `build-tools` is refused by a Fledge that isn't the app of a release.

### Fixed

- `fledge ios project` and `fledge android project` compile a gem whose `extconf.rb` asks mkmf for a value of the phone's, as with `check_sizeof` or `check_signedness`, where the build stopped.
- On macOS and Linux, `fledge android project` compiles gems' extensions when the Android NDK, the output folder, or the temporary folder has a space in its path, where the compilers stopped. It builds in a folder of its own without one, and refuses the build, naming the folder to move, when it can't make one.
- An Android app no longer asks for the permissions `READ_PHONE_STATE`, `READ_EXTERNAL_STORAGE`, and `WRITE_EXTERNAL_STORAGE`, which Android's Gradle plugin added to every app because of Ruby's library in it.
- An app no longer holds the `Makefile`, logs, object files, static archives, or build options that compiling its gems wrote. Many of them showed folders of the computer that built the app, and made two builds of one project differ ([What a gem's build writes for itself](docs/reference/differences.md#what-a-gems-build-writes-for-itself)).
- On Alpine, whose `tar` is BusyBox's, `fledge build` says to install GNU tar before it compiles anything, where it failed to pack the app after compiling its gems.
- `fledge build --from` builds from an app whose folder, or `.app`, was renamed, and from one installed from a `.deb`, which it refused, saying the app has no program of the folder's name.
- `fledge build --from` an installed app, or a mounted AppImage, leaves out what the installer added, such as a setup program's `uninstall.exe`, which the new app's archive held.
- The `fledge` app, and the Fledge that `build-tools` puts in an app, hold the license of the `elftools` gem, whose package has no copy of it, and which v0.31.0's app lacks.
- `fledge build` on Linux with musl builds an app with a gem whose Rust extension it compiles, which it refused for needing `libgcc_s.so.1`: it links GCC's static unwinder into the extension, so the app runs on a computer without that library ([Linux with musl](docs/how-to/native-gems.md#linux-with-musl)).
- `fledge build` reads a `fledge.kdl` that has a space or a comment after a node's closing brace, which it refused as "not KDL 2", and a build no longer waits for ever on a `fledge.kdl` with a block comment that never ends, or fails with a Ruby exception on a string that a backslash ends the text in: each is refused.
- `fledge ios run` reads a program's output and exit status when simctl says the app "did launch, but has since exited or crashed". On a busy Mac, simctl says so for an app whose program ran to its end before simctl read the Simulator's answer, and the run failed with that message.

## [0.31.0] - 2026-12-19

### Removed

- **Breaking:** a release no longer publishes `fledge-VERSION.gem`. Install the `fledge` app that each release publishes for your platform, as [Install Fledge](docs/how-to/install-fledge.md) says.

## [0.30.3] - 2026-12-19

### Changed

- PyPA's manylinux images 2026.12.19-1, from 2026.12.11-1.

## [0.30.2] - 2026-12-19

### Added

- Each release publishes `fledge` as an app for every desktop platform, built with Fledge from the release's commit on the platform's default runtime: `fledge-PLATFORM.tar.gz`, or `fledge-PLATFORM.zip` on Windows, beside the release's `SHA256SUMS`. Unpack it and put its folder on your `PATH`, or install it with mise: it needs no Ruby, Bundler, or compiler, and installing it compiles nothing ([Install Fledge](docs/how-to/install-fledge.md)). A project then needs no `fledge` line in its `Gemfile`, and a program with no `Gemfile` needs no Ruby to build. Fledge is still a gem from its release tag on GitHub, for a project that keeps it in its `Gemfile`.

## [0.30.1] - 2026-12-18

### Added

- `x86_64-linux-musl` and `aarch64-linux-musl` are platforms again: `fledge build` on Linux with musl, such as Alpine, on x86-64 or ARM64, builds an app that runs on Linux with musl on the same processor. Each one's default runtime takes [Outfit's](https://github.com/outfit-rb) default musl ruby, and its opt-in runtime, for a project that chooses [`opt-in-components`](docs/reference/fledge-kdl.md#opt-in-components), takes Outfit's opt-in musl ruby and AppImage's runtime, for a windowed app's AppImage. An app for musl Linux gets no `.deb`. `fledge build` refuses a gem compiled for glibc there, and says to use the gem's build for musl or to compile it from source ([Linux with musl](docs/how-to/native-gems.md#linux-with-musl)).

### Changed

- llvm-mingw 20261215, from 20261202.

## [0.30.0] - 2026-12-16

### Changed

- **Breaking:** on macOS, Linux, iOS, and Android, an app's Ruby takes its locale from the environment, as `ruby main.rb` does, where Fledge chose a UTF-8 locale when the environment named none, or the C locale. A double-click, a service manager, `env -i`, and iOS start a program with no locale, so there `Encoding.default_external`, `Encoding.find("locale")`, and `Encoding.find("filesystem")` are US-ASCII, and a string outside ASCII, such as `__dir__` in a folder named `José`, raises `Encoding::CompatibilityError` when you join it with UTF-8 text and `ArgumentError` when you match it with a regular expression. A Ruby the app starts takes the same locale. On Android they stay UTF-8, since Android's C library gives every program a UTF-8 locale. An app with a `Gemfile` that starts with no locale from a folder named outside ASCII stops before your program runs, with the `Encoding::CompatibilityError` that Bundler raises under `bundle exec` for a Ruby in such a folder. To read UTF-8 everywhere, make the first line of your program `Encoding.default_external = Encoding::UTF_8`, and put the rest of it in files that line's file requires: Ruby then reads the files you open, the paths it gives you, and the files you require as UTF-8, while `ARGV`, `ENV`, and the first file's `__FILE__` and `__dir__` keep the encoding the locale gave them. Or name the encoding where you read text, as in `File.read(path, encoding: "UTF-8")`.
- **Breaking:** on Windows, an app's launcher, and the runtime's `ruby.exe` and `rubyw.exe`, keep the system's ANSI code page, as RubyInstaller's `ruby.exe` does, where they declared UTF-8 as the process's code page. A library that takes a path as a narrow string reads it in that code page, as under `ruby.exe`, so in an app in a folder whose name holds a character outside the system's code page, such as `C:\Users\日本\` on a Windows whose code page is Windows-1252, it doesn't find a file in that folder: `Fiddle::Handle.new` raises `Fiddle::DLError` ("No such file or directory") for a library there; a gem that loads its DLL through ffi, which calls `LoadLibraryExA`, fails with "The specified module could not be found"; and on x64 Windows, OpenSSL doesn't read the certificate authorities the runtime carries, so an HTTPS request fails with "certificate verify failed (unable to get local issuer certificate)". A windowed app's `Encoding.find("locale")` is the system's code page, such as Windows-1252, as under `rubyw.exe`, and a C extension's `fopen` reads its path in that code page. Name the encoding you mean where your program reads text, as in `File.read(path, encoding: "UTF-8")`, and pass paths to Windows' wide (`W`) functions.
- Outfit's rubies 0.3.2, from 0.3.1.

### Fixed

- On macOS and Linux, an app started with no locale, or in the C locale, starts when `GEM_HOME`, or another variable that Ruby, RubyGems, or Bundler reads, is set to a path outside ASCII, such as `/home/José/gems`, and when the app's folder and a folder on `PATH` both have names outside ASCII, as `ruby main.rb` starts there. It stopped with "could not set up this app's environment".

## [0.29.0] - 2026-12-14

### Added

- macOS, iOS, and Android have an opt-in runtime, built on [Outfit's](https://github.com/outfit-rb) opt-in ruby for the platform, as Linux and Windows have. A project that chooses [`opt-in-components`](docs/reference/fledge-kdl.md#opt-in-components) builds on it on every platform, where on these three it built on the default runtime and `fledge build` said `opt-in-components: nothing, since arm64-darwin has no opt-in runtime and the app is on its default runtime`. These opt-in runtimes contain no component under a license that asks more than a notice, and the line `fledge build` prints says so: `opt-in-components: arm64-darwin's opt-in runtime, which holds no component under a license Outfit rules "opt-in only"`.

### Changed

- **Breaking:** `fledge build --from` an app that Fledge 0.28.0 or earlier built on macOS for a project that chooses `opt-in-components` is refused, since that app holds macOS's default runtime and the project now chooses its opt-in runtime. The message says that `opt-in-components` in `fledge.kdl` changes the runtime, which `--from` keeps, and to build the project with `fledge build`. Do that once, and build from the new app after.
- **Breaking:** `build`, a node at the top level of `fledge.kdl`, gives the app's [build number](docs/reference/fledge-kdl.md#how-each-system-reads-the-build) in place of `build` in the `macos` node, which fledge refuses with the line to write, and the `macos` node goes with it, since nothing else is in it. A project that wrote `macos { build "1.2.417" }` writes `build "1.2.417"`. A windowed Mac app's and an iOS app's `CFBundleVersion` is the build number, and their `CFBundleShortVersionString` stays the version's numbers. An iOS project's `CURRENT_PROJECT_VERSION` is the build number. An Android app's `versionCode` is a build of one number as it is, and a build of two or three numbers made as a version's is, so `"1.2.417"` is 1002417, and `fledge android project` refuses a build that Android can't take, with the reason. Without `build`, the `versionCode` comes from `version`, as before, and a project that has shipped on Android that way gives a first `build` a greater code than its last: after version 1.2.3, whose code is 1002003, `build "417"` gives 417, and phones refuse the update, as they do when a build with periods becomes a build of one number. Without `build`, it comes from `version`, as before.
- An app for ARM64 Linux (`aarch64-linux`) built on the opt-in runtime contains, in `notices/sources/fledge-programs/`, the source of its launcher and of `bin/ruby` with `BUILD.txt`, which says how to link them again with another glibc, and its notices list glibc 2.28's start code, which both programs contain and which has no exception for linking. Its source, which Outfit's ruby carries, is in `notices/outfit/sources/glibc/`.
- The line `fledge build` prints for `opt-in-components` names each component of the opt-in runtime under a license that [Outfit rules](https://github.com/outfit-rb/build-tools/blob/trunk/docs/contributors/licensing.md) "opt-in only", which besides the LGPL and the CPL-1.0 are the MPL-2.0 and the CC-BY-2.5, where it named only the components under the LGPL and the CPL-1.0.
- A default Windows runtime's `notices/sources/` no longer holds NSIS's source, so no default app contains it: it is under the CPL-1.0, which Outfit rules "opt-in only". The release still publishes it beside the runtime, and an app built on the opt-in runtime contains it.
- `fledge build`, `fledge ios project`, and `fledge android project` print each path on standard output as an absolute path, where they printed it as `--out` was written, such as `dist/Pond-arm64-darwin.tar.gz`, which doesn't exist from where a script is when it changes folders after the build. Standard output still holds one path to a line and nothing else.
- `fledge build` tells you to upgrade Fledge, and gives the address of its [releases](https://github.com/setdef/Fledge/releases), when GitHub answers 404, 410, or 451 (a file withheld for legal reasons) for a runtime or the `SHA256SUMS` of your version, where it said only that it could not download the file, or that your version has no release. A failure that says nothing about the version, such as no network, a timeout, a server's error, or a mirror that lacks the file, doesn't. The message also says how to build on runtimes you built yourself. See [When the release no longer has the runtime](docs/how-to/runtimes.md#when-the-release-no-longer-has-the-runtime).
- `fledge ios project`, and so `fledge ios run`, writes an app's Xcode project with about a third fewer processor seconds, and in less time: `examples/hello` takes 5.2 processor seconds in place of 8.8. The Xcode tools that finish the app's frameworks, `install_name_tool` and `plutil`, start once for all of them, not once for each.

## [0.28.0] - 2026-12-14 [YANKED]

### Changed

- **Breaking:** `build-tools` puts NSIS in a Windows app's `tools` folder only when the project chooses `opt-in-components`, since NSIS's `makensis` holds LZMA's compressor, under the CPL-1.0. On a default runtime the build says that it leaves NSIS out, and `fledge build --from` such an app refuses to write a setup program, with the line that would have put NSIS there. A project that has an app write setup programs from itself adds the line, or leaves `nsis` out of the new project's `installers`.
- `fledge build` reads `accept-additional-license-obligations` back on standard error, in one block after the gems compile and before the paths: for each choice, what the app or its installers contain because of it, with its license where fledge knows it, and otherwise that the license is the developer's to check. It replaces the line that began `Building on`, and the lines that began `Carrying` and said which libraries a Mac app copies.
- **Breaking:** one node of `fledge.kdl`, `accept-additional-license-obligations` at the top level, holds every choice that adds to what a developer owes, each [chosen by writing it](docs/reference/fledge-kdl.md#accept-additional-license-obligations) in braces: `opt-in-components` builds on the opt-in runtime of every platform that has one, and takes AppImages, `libraries` lists the macOS libraries a build copies from the developer's computer into the app, and `visual-c-runtime` copies Microsoft's Visual C++ DLLs from it into a Windows app. A project that wrote `accept-additional-license-obligations #true` in v0.27.0 writes `accept-additional-license-obligations { opt-in-components }` instead; one that wrote `macos { carried-libraries "libSDL3.0.dylib" }` writes `accept-additional-license-obligations { libraries "libSDL3.0.dylib" }`, and the copies are in the app's `lib/shipped` where they were in `lib/carried`; and one that wrote `windows { visual-c-runtime local }` writes `accept-additional-license-obligations { visual-c-runtime }`. `windows { visual-c-runtime central }` stays, and a project that writes both choices is refused. fledge refuses each of those forms, a node with no choice, and a library of another system than macOS in `libraries`, with a message that gives the line to write instead.
- **Breaking:** an AppImage comes only with the opt-in. A windowed app with no `installers` node gets `appimage` among its default installers only when its project writes `accept-additional-license-obligations { opt-in-components }`, and a Linux build refuses `installers appimage` in any other project: `fledge build` exits 1 before it builds anything, says on standard error that the line to write is `accept-additional-license-obligations #true` at the top level of `fledge.kdl`, and writes nothing. AppImage's runtime links libfuse, under the LGPL-2.1, so only the opt-in runtime contains it, with the sources of both: a default Linux runtime, and an app built on it, hold neither AppImage's runtime nor `notices/sources/`, and a release publishes `-lgpl-sources.tar.gz` for a Linux platform's opt-in runtime only. A project that ships an AppImage adds the line, which also moves its Windows builds to the opt-in runtime; any other project takes `appimage` out of its `installers`. A build for macOS or Windows ignores `appimage` in a list, as before.
- **Breaking:** an app for ARM64 Linux (`aarch64-linux`) built on the default runtime needs glibc 2.39 or newer, such as Debian 13's, Ubuntu 24.04's, or AlmaLinux 10's, where it needed 2.28. It doesn't start on Debian 12, Ubuntu 22.04, AlmaLinux 9, or older systems, and its `.deb` depends on `libc6 (>= 2.39)`. To ship to those systems, opt in with `accept-additional-license-obligations #true`, after you read [what that asks of you](docs/reference/fledge-kdl.md#accept-additional-license-obligations): the opt-in runtime for ARM64 still runs on glibc 2.28. It contains glibc's start code, under the LGPL-2.1-or-later, and that code's source, which adds about 19 MB to the app. Compiling a gem, or writing its commands, on the default runtime needs glibc 2.39 on the computer that builds too, and on an older one `fledge build` stops and says so. Apps for x86-64 Linux still run on glibc 2.28, on both runtimes. [The oldest Linux an app runs on](docs/reference/platforms.md#the-oldest-linux-an-app-runs-on) lists each.
- On Windows, a setup program built on a default runtime is compressed with NSIS's bzip2 module, solid, which has no license term beyond a notice, in place of its LZMA module, which is under the CPL-1.0. A setup program built on the opt-in runtime keeps LZMA. For an app of 71 MB with its whole runtime, the setup program is 21.2 MB where it was 18.2 MB, and installs in 6.2 seconds where it took 5.5. The default Windows runtime has the stub for bzip2 and not LZMA's.
- Apps on every platform contain Ruby 4.1.0-preview2, from [outfit-rb/builds](https://github.com/outfit-rb/builds) v0.3.1, in place of Ruby's master of 2026-12-12, which v0.27.0's contain. Each later version of Fledge contains the newest preview, release candidate, or release of Ruby that Outfit has built. `RUBY_DESCRIPTION` says `4.1.0preview2`, and RubyGems and Bundler read the version as `4.1.0.preview2` where they read `4.1.0.dev`, so a gem that requires Ruby 4.1.0-preview2 or newer installs. The preview is older than v0.27.0's Ruby, and lacks what Ruby's master took after it. Two of those changes are fixes for reported security faults: without them, verifying a server's hostname raises an OpenSSL error or a `NoMethodError`, where it should fail, when the certificate's `subjectAltName` is malformed ([4c71d35b13](https://github.com/ruby/ruby/commit/4c71d35b13)), and on Windows `socketpair` doesn't check that the connection it accepts is the one it opened ([d9606e8ab2](https://github.com/ruby/ruby/commit/d9606e8ab2)). A third is the class `AbstractMethodError`, so a program that uses it raises a `NameError` ([225a6e747a](https://github.com/ruby/ruby/commit/225a6e747a)). An app that needs any of them can stay on v0.27.0 until Ruby's next preview or release candidate.
- On Windows, iOS, and Android, `require "openssl"` sets `SSL_CERT_FILE` in the app's `ENV` to the CA certificates the runtime contains, where it set `PORTABLE_RUBY_SSL_CERT_FILE`, and leaves `ENV` as it is when `SSL_CERT_FILE` or `SSL_CERT_DIR` is set already. A program that the app starts after that receives the variable, and one that reads it, such as curl, trusts the same certificates.
- Desktop runtimes contain Bundler 4.1.1, where v0.27.0's contain 4.1.2. A project whose `Gemfile.lock` ends with `BUNDLED WITH 4.1.2` still builds when the lockfile has that Bundler's checksum, and then ships Bundler 4.1.2 in the app as well. To use the runtime's, run `gem install bundler -v 4.1.1`, then `bundle update --bundler=4.1.1`.

## [0.27.0] - 2026-12-14 [YANKED]

### Changed

- **Breaking:** `accept-additional-license-obligations #true`, at the top level of `fledge.kdl`, opts the whole project in to the licenses of the [opt-in runtimes](docs/reference/fledge-kdl.md#accept-additional-license-obligations), on every platform, in place of `copyleft-runtime` in the `linux` and `windows` nodes. fledge refuses `copyleft-runtime` wherever it is written, with a message that gives the line to write instead. A project that wrote `copyleft-runtime #true` in one system's node writes `accept-additional-license-obligations #true` at the top level, and then builds on the opt-in runtime of every platform that has one, the other system's included. A project that wrote `copyleft-runtime #false` deletes the line, since the node takes only `#true`. The runtimes are called by Outfit's names, default and opt-in, in the documents, the messages, and the release files: a release's files for an opt-in runtime end `-PLATFORM-optin` where they ended `-PLATFORM-copyleft` (`.tar.gz`, `.spdx.json`, `-NOTICES.txt`, and `-optin-lgpl-sources.tar.gz`), the name and namespace in its SBOM say `optin`, and the reference's anchor `fledge-kdl.md#copyleft-runtimes` is `fledge-kdl.md#accept-additional-license-obligations`. `fledge build --from` counts an app that an earlier Fledge built on a copyleft runtime as opted in. A build for macOS, iOS, or Android, which have no opt-in runtime, builds a project that opts in on the default runtime, and says so on standard error.

## [0.26.0] - 2026-12-14

### Changed

- **Breaking:** an app built for iOS contains the ruby that [Outfit](https://github.com/outfit-rb) builds from Ruby's master at 8e92f5f0cb, of 2026-12-12, and publishes, in place of Fledge's build of Ruby 4.1.0-preview2. The app's `RUBY_DESCRIPTION` says `4.1.0dev`, and RubyGems and Bundler read its version as `4.1.0.dev`, which they order below `4.1.0.preview2`, so a gem that requires Ruby 4.1.0-preview2 or newer doesn't install there. Its CA certificates are the Common CA Database's, under CDLA-Permissive-2.0, in place of curl's extract of Mozilla's, under MPL-2.0. Ruby's library is Outfit's `OutfittedRuby.framework`, in `OutfittedRuby.xcframework`, and `FledgeRuby.framework` in `FledgeRuby.xcframework` is Fledge's own, linked against it, which holds the embedding API and exports only that, so a host that calls `fledge_ruby_run_app` through `@import FledgeRuby` keeps working. `FledgeRuby.framework` no longer holds Ruby's headers: a host that includes `ruby.h` through it must include `<OutfittedRuby/ruby.h>` instead, and `fledge ios project` refuses a host's `project.yml` that lists `FledgeRuby.xcframework` among a target's dependencies without `OutfittedRuby.xcframework`, so add it beside it with `embed: true`. The frameworks of Ruby's own extensions are named `outfittedrubyext.FEATURE.EXT` in place of `fledgerubyext.FEATURE.EXT`. Ruby asks each extension for its `ruby_abi_version`, as a development build of Ruby does on a desktop, so an extension that defines none, such as a Rust extension written without it, no longer loads: define it as `test/fixtures/rust_lengths` does. Outfit's notices and SBOM for the ruby are in the app's `notices/outfit/`, and its `notices/NOTICES.txt` lists what Fledge adds to the ruby.

### Fixed

- `fledge build` takes every run path that isn't relative to the file out of the compiled files of a gem in a folder of the project that has no extension and no executable, such as a file its developer compiled into `lib`, as it does for every other gem, and out of the libraries they load. It had shipped them with the run paths of the computer that built them. See [Run paths](docs/how-to/native-gems.md#run-paths).
- `fledge build` refuses a gem in a folder of the project that has no extension and no executable when a compiled file of it needs a library that the computers the app goes to may lack, as it refuses any other gem. It shipped such a gem before, and the app couldn't load the file on a computer that lacked the library. The message gives the line of `fledge.kdl` that allows the library, where one could. It also warns, as it does for every gem, when such a file needs a newer glibc than the runtime's.
- `fledge build` no longer reads, cleans, or refuses a compiled file in a gem in a folder of the project that the app doesn't ship: one in the folder the build goes to, such as the compiled files of an earlier build, or in a folder that holds a `CACHEDIR.TAG`.

## [0.25.0] - 2026-12-14

### Changed

- **Breaking:** an app built for Android contains the ruby that [Outfit](https://github.com/outfit-rb) builds from Ruby's master at 8e92f5f0cb, of 2026-12-12, and publishes, in place of Fledge's build of Ruby 4.1.0-preview2. The app's `RUBY_DESCRIPTION` says `4.1.0dev`, and RubyGems and Bundler read its version as `4.1.0.dev`, which they order below `4.1.0.preview2`, so a gem that requires Ruby 4.1.0-preview2 or newer doesn't install there. Its CA certificates are the Common CA Database's, under CDLA-Permissive-2.0, in place of curl's extract of Mozilla's, under MPL-2.0. Ruby's library is Outfit's `libruby.so`, in `libs/OutfittedRuby.aar`, and `libfledgeruby.so` in `libs/FledgeRuby.aar` is Fledge's own, linked against it, which holds the embedding API and exports only that, so a host that calls `org.setdef.fledge.FledgeRuby` or `fledge_ruby_run_app` keeps working, and a native library of a host's that calls Ruby's C API must link `libruby.so` in place of `libfledgeruby.so`. Ruby asks each extension for its `ruby_abi_version`, as a development build of Ruby does on a desktop, so an extension that defines none, such as a Rust extension written without it, no longer loads: define it as `test/fixtures/rust_lengths` does. Outfit's notices and SBOM for the ruby are in the app's `notices/outfit/`, and its `notices/NOTICES.txt` lists what Fledge adds to the ruby.

### Removed

- **Breaking:** an Android app no longer contains `libfledgeext.so`, and its runtime no longer opens it. A host that loads it by name, with `System.loadLibrary("fledgeext")` or in a list of libraries such as SDL's `getLibraries()`, fails to load it: take `fledgeext` out of the host's list. The library held nothing, since each gem's extension is a file of its own, `libfledgeext.FEATURE.so`, which Ruby loads when a program requires it.

### Fixed

- `fledge build` takes every run path that isn't relative to the file out of the compiled files of a gem in a folder of the project, and out of the libraries they load, as it does for every other gem. v0.24.0 shipped them with the run paths of the computer that built them. See [Run paths](docs/how-to/native-gems.md#run-paths).
- `fledge build` on macOS no longer stops on a file that begins like a Mach-O file but is another, such as a Java class file in a gem's `test` folder, which it had reported as a Mach-O file it could not read. Such a file ships as it is. A Mach-O file that `fledge build` can't read still stops the build, and the message names it.
- On macOS, `fledge build` takes the run paths that aren't relative to the file out of each part of a universal Mach-O file, whichever run paths the other parts list. It had read only the part for the computer's processor, so it stopped when the parts listed different run paths, or shipped a part with a run path that should have gone.

## [0.24.0] - 2026-12-13

### Added

- On Windows, the class `AbstractMethodError` ([225a6e747a](https://github.com/ruby/ruby/commit/225a6e747a)), which v0.23.0's ruby lacked, so a program that uses it doesn't raise a `NameError`.
- On Windows, a [copyleft runtime](docs/reference/fledge-kdl.md#copyleft-runtimes), on Outfit's opt-in ruby, for a project that sets `copyleft-runtime #true` in `windows`. It contains the same components as the default runtime.

### Changed

- On Windows, the DLLs that gems' extensions import, such as `libz-1.dll` and those `visual-c-runtime local` copies, are in the app's `ruby\bin`, beside Ruby's DLL, in place of `ruby\bin\ruby_builtin_dlls`.
- **Breaking:** an app built for Windows contains the ruby that [Outfit](https://github.com/outfit-rb) builds from Ruby's master at 8e92f5f0cb, of 2026-12-12, and publishes, in place of Fledge's build of Ruby 4.1.0-preview2. The app's `RUBY_DESCRIPTION` says `4.1.0dev`, and RubyGems and Bundler read its version as `4.1.0.dev`, which they order below `4.1.0.preview2`, so a gem that requires Ruby 4.1.0-preview2 or newer doesn't install there. Its CA certificates are the Common CA Database's, under CDLA-Permissive-2.0, in place of curl's extract of Mozilla's, under MPL-2.0. On ARM64, the ruby contains LLVM's C++ runtime, `libc++.dll` and `libunwind.dll`, in `ruby\bin`, so a precompiled gem that needs it runs on any computer. Outfit's notices and SBOM for the ruby are in the app's `notices/outfit/`, and its `notices/NOTICES.txt` lists what Fledge adds to the ruby.

### Fixed

- `fledge build` takes every run path (RUNPATH, RPATH, `LC_RPATH`) that isn't relative to the file out of the compiled files of a desktop app's gems, whoever compiled them, and out of the libraries a macOS app carries; `@executable_path` goes too. On macOS, a gem whose library only a run path that goes could reach is refused, and the message says which run path was taken out. See [Run paths](docs/how-to/native-gems.md#run-paths).
- On Windows, an app with a gem whose C++ extension `fledge build` compiles builds, and runs on a computer with no MSYS2. On x64, the extension has GCC's C++ runtime linked into it; on ARM64, the app contains LLVM's, `libc++.dll` and `libunwind.dll`. The build had failed at the extension's link on x64.
- On x64 Windows, `fledge build` refuses a gem whose compiled file needs GCC's C++ runtime DLLs with the way that ships the gem: compiling it from its source.

### Security

- On Windows, verifying a server's hostname fails, as it should, when the certificate's `subjectAltName` is malformed, where v0.23.0's ruby raised an OpenSSL error or a `NoMethodError` ([4c71d35b13](https://github.com/ruby/ruby/commit/4c71d35b13)).

### Removed

- **Breaking:** the mobile runtimes' embedding API no longer has `fledge_ruby_add_extension`, and a host can no longer register an extension it links into the app. No project that Fledge writes calls it: each gem's extension is a file of its own (a framework on iOS, a native library on Android) that Ruby loads from the path where a desktop has it. Build an extension a host links as a gem's extension, so that `require` finds its file.

## [0.23.0] - 2026-12-13

### Added

- On aarch64 Linux, the class `AbstractMethodError` ([225a6e747a](https://github.com/ruby/ruby/commit/225a6e747a)), which v0.22.0's ruby lacked, so a program that uses it doesn't raise a `NameError`.

### Changed

- **Breaking:** an app built for aarch64 Linux contains the ruby that [Outfit](https://github.com/outfit-rb) builds from Ruby's master at 8e92f5f0cb, of 2026-12-12, and publishes, in place of Fledge's build of Ruby 4.1.0-preview2: Outfit's default ruby, or on the [copyleft runtime](docs/reference/fledge-kdl.md#copyleft-runtimes) its opt-in ruby. The default runtime doesn't contain libxcrypt, so there `String#crypt` computes only the traditional DES hash, and for a `$6$` (SHA-512) or `$y$` (yescrypt) salt returns another result than v0.22.0 did, without an error; opt in for `linux` if your app hashes passwords that way. Ruby is a shared library in the app, `lib/libruby.so.4.1`, which the app's program loads when it starts. The app's `RUBY_DESCRIPTION` says `4.1.0dev`, and RubyGems and Bundler read its version as `4.1.0.dev`, which they order below `4.1.0.preview2`, so a gem that requires Ruby 4.1.0-preview2 or newer doesn't install there. Outfit's notices and SBOM for the ruby are in the app's `notices/outfit/`, and its `notices/NOTICES.txt` lists what Fledge adds to the ruby. `fledge build` on the copyleft runtime names libxcrypt among its copyleft components.

### Security

- On aarch64 Linux, verifying a server's hostname fails, as it should, when the certificate's `subjectAltName` is malformed, where v0.22.0's ruby raised an OpenSSL error or a `NoMethodError` ([4c71d35b13](https://github.com/ruby/ruby/commit/4c71d35b13)).

## [0.22.0] - 2026-12-13

### Added

- On macOS and x86_64 Linux, the class `AbstractMethodError` ([225a6e747a](https://github.com/ruby/ruby/commit/225a6e747a)), which v0.21.0's ruby lacked, so a program that uses it doesn't raise a `NameError`.

### Changed

- **Breaking:** an app built for macOS or x86_64 Linux contains the ruby that [Outfit](https://github.com/outfit-rb) builds from Ruby's master at 8e92f5f0cb, of 2026-12-12, and publishes, in place of Fledge's build of Ruby 4.1.0-preview2: Outfit's default ruby, or on x86_64 Linux's [copyleft runtime](docs/reference/fledge-kdl.md#copyleft-runtimes) its opt-in ruby. On macOS, Ruby is a shared library in the app, `lib/libruby.4.1.dylib`, which the app's program loads when it starts and a gem's extension that `fledge build` compiles links. On x86_64 Linux, the default runtime doesn't contain libxcrypt, so there `String#crypt` computes only the traditional DES hash, and for a `$6$` (SHA-512) or `$y$` (yescrypt) salt returns another result than v0.21.0 did, without an error; opt in for `linux` if your app hashes passwords that way. The app's `RUBY_DESCRIPTION` says `4.1.0dev`, and RubyGems and Bundler read its version as `4.1.0.dev`, which they order below `4.1.0.preview2`, so a gem that requires Ruby 4.1.0-preview2 or newer doesn't install there. Outfit's notices and SBOM for the ruby are in the app's `notices/outfit/`, and its `notices/NOTICES.txt` lists what Fledge adds to the ruby. `fledge build` on the copyleft runtime names libxcrypt among its copyleft components.
- On iOS, a gem's extension that an `extconf.rb`, a Rakefile, or Rust (through `rb_sys`) builds ships as a framework of the app, `fledgeext.FEATURE.bundle`, which Ruby loads from the path where a desktop's Ruby loads the extension's file, as it loads Ruby's own extensions, so `$LOADED_FEATURES` holds that path: for a Rakefile's, the path in the gem where the build left it. A Rust extension for iOS builds as the gem's `Cargo.toml` says, as on a desktop, which for an extension is a `cdylib`. It had been linked into the app through `FledgeExtensions.xcframework`, and `$LOADED_FEATURES` held only its feature. A static library that an `extconf.rb` links from outside its gem, as one that links SDL3 for an app whose host calls SDL3 too, ships as a framework of its own, `fledgelib.NAME`, which the app links and the extension links in its place, so the app contains one copy of it.
- On Android, a gem's extension that a Rakefile or Rust (through `rb_sys`) builds ships as a native library of the app's own, `libfledgeext.FEATURE.so`, which Ruby loads from the path where a desktop's Ruby loads it, so `$LOADED_FEATURES` holds that path: for a Rakefile's, the path in the gem where the build left it, and for a Rust extension, its path under the gem's require path. Each had been linked into `libfledgeext.so`, and `$LOADED_FEATURES` held only its feature. A Rust extension for Android now builds as the gem's `Cargo.toml` says, as on a desktop, which for an extension is a `cdylib`.
- manylinux_2_28 2026.12.11-1, from 2026.12.09-1.

### Security

- On macOS and x86_64 Linux, verifying a server's hostname fails, as it should, when the certificate's `subjectAltName` is malformed, where v0.21.0's ruby raised an OpenSSL error or a `NoMethodError` ([4c71d35b13](https://github.com/ruby/ruby/commit/4c71d35b13)).

### Fixed

- On Linux, an app no longer ships the folder where `fledge build` unpacked the runtime in the RUNPATH of a gem's compiled extension, which Linux's loader searches first for the libraries the extension needs. `fledge build` takes every folder that isn't relative to the file out of the RUNPATH and RPATH of each file it compiled, and keeps the ones that start with `$ORIGIN`. A file left with none keeps `$ORIGIN`. See [Compile from source](docs/how-to/native-gems.md#compile-from-source).

### Removed

- **Breaking:** musl Linux is no longer a platform. `x86_64-linux-musl` and `aarch64-linux-musl` have no runtime, so `fledge build` on Alpine or another Linux with musl stops with `Fledge has no runtime for this computer's platform`, and releases hold no musl runtime. Build on a Linux with glibc 2.28 or newer instead. Apps built for musl Linux with v0.20.0 or earlier keep running.

## [0.21.0] - 2026-12-12

### Added

- `ship-ignored` in `fledge.kdl` lists the files and folders an app ships though git ignores them, such as `ship-ignored "public/assets"`. A build fails when the project lacks one. See [ship-ignored](docs/reference/fledge-kdl.md#ship-ignored).

### Changed

- **Breaking:** an app no longer holds the files that git ignores in its project, such as a `.env`, logs, or built assets, where v0.20.0 shipped them without saying so. `fledge build` and the phones' commands list on standard error what they left out. List what your app needs in `fledge.kdl`'s `ship-ignored`. The programs, the `Gemfile`, and its lockfile ship whether or not git ignores them, and fledge says which did. Each submodule's own rules hold for its files, and outside a git repository the project's `.gitignore` files hold. See [The project's files](docs/reference/built-app.md#the-projects-files).
- **Breaking:** an app no longer holds what git ignores in the folder of a path gem outside the project, unless the gem's gemspec lists the file, it is under a require path, or a compiled file of the gem loads it. The build lists what it left out, by gem. See [What ships of a gem from git or a folder](docs/how-to/gem-sources.md#what-ships-of-a-gem-from-git-or-a-folder).
- **Breaking:** a build of a project that is in a git repository, or that holds a `.gitignore`, fails when git isn't on `PATH` or refuses the repository, as it does one that another user owns, and gives git's reason. v0.20.0 needed git only for a gem from git.
- **Breaking:** an app no longer holds the `.git` of a submodule or of another repository inside its project.

## [0.20.0] - 2026-12-11

### Changed

- **Breaking:** `fledge ios project` and `fledge android project` refuse a gem's host (`gem=` on `fledge.kdl`'s `host`) that holds a file, folder, or link at `fledge` or under it, naming the gem and the path, and write nothing. That folder holds the app's program, its gems, and Ruby, so a gem's host that changed them gave the app a Ruby other than the one `bundle exec` gives it. v0.19.2 accepted such a host. A host in a folder of the project goes on as it was. Take what the host holds at `fledge` out of it.

### Fixed

- On Windows, on x64 and on ARM64, `fledge build` compiles a gem's C extension with the MSYS2 in or beside the folder of the Ruby that runs fledge, where RubyInstaller puts it, as `bundle install` does. It looked beside the runtime's Ruby instead. With RubyInstaller's devkit and no other MSYS2, the build stopped with `MSYS2 could not be found`. With another MSYS2 in `C:\msys64`, as GitHub's Windows runners have, it used that one, and stopped in a gem's `extconf.rb`, or in `make` with `Error 127` on x64 or `Segmentation fault` on ARM64. `MSYS2_PATH` still comes first. See [Compile from source](docs/how-to/native-gems.md#compile-from-source).
- `fledge ios project` and `fledge android project` take a `host`'s `gem=` only from a gem the app gets from its lockfile for that phone, as [A host in a gem](docs/reference/fledge-kdl.md#a-host-in-a-gem) says. A path gem inside the project that `BUNDLE_WITHOUT` leaves out gave its host, where the same gem outside the project was refused; both are refused now, naming the gem.
- `fledge ios project` and `fledge android project` no longer stop with a backtrace (`Errno::EEXIST`) when a `host`'s link meets a file or folder of fledge's at the same path, such as a `build.gradle` that links to another file of the host. A host's file, folder, or link takes the place of whatever fledge has at its path. A host whose `build.gradle` is no file, that has a file where the app's icon goes, or that replaces a native library fledge built for an Android extension, is refused with a message that names the host's path.

## [0.19.2] - 2026-12-11

### Added

- On glibc Linux, `fledge build` warns when a gem's compiled file needs a newer libstdc++ than a Linux with glibc 2.28 can have (a `GLIBCXX` version newer than 3.4.24, or a `CXXABI` version newer than 1.3.11), naming the gem, the file, and the version it needs. Before, a C++ gem built on a computer with a newer GCC could build with no warning and fail to load on an older Linux with `version 'GLIBCXX_3.4.29' not found`. See [Linux: the libstdc++ an app needs](docs/how-to/native-gems.md#linux-the-libstdc-an-app-needs).
- `fledge.kdl`'s `copyleft-runtime` in the `linux` and `windows` nodes, `#false` by default: `#true` builds every app for that system on its platform's copyleft runtime, and fledge names the runtime's copyleft components and their licenses on standard error. `x86_64-linux` and `aarch64-linux` have a copyleft runtime, which holds the same components as their default one; on musl Linux and Windows, which have none, a build with `#true` fails. See [Copyleft runtimes](docs/reference/fledge-kdl.md#copyleft-runtimes).
- `gem=` on `fledge.kdl`'s `host`, in the `ios` and `android` nodes, which takes the host from a folder in a gem the app locks, as `host "phone/ios" gem="cool_views"` does, where `host` took only a folder in the project. `fledge ios project` and `fledge android project` copy it from the version in `Gemfile.lock`, so a project needs no copy of a framework's host. See [A host in a gem](docs/reference/fledge-kdl.md#a-host-in-a-gem).

### Changed

- The runtimes for every platform carry Ruby 4.1.0-preview2, built from its release, in place of a snapshot of Ruby's master. An app's `RUBY_DESCRIPTION` names `4.1.0preview2`, and RubyGems and Bundler read its version as `4.1.0.preview2` where they read `4.1.0.dev`. Later previews, release candidates, and releases of Ruby 4.1 reach the runtimes as Fledge's pins move to them. These runtimes lack three changes that 0.19.1's have, since Ruby's master took them after 4.1.0-preview2. Two are fixes for reported security faults: without them, verifying a server's hostname raises an OpenSSL error or a `NoMethodError`, where it should fail, when the certificate's `subjectAltName` is malformed ([4c71d35b13](https://github.com/ruby/ruby/commit/4c71d35b13)), and on Windows `socketpair` doesn't check that the connection it accepts is the one it opened ([d9606e8ab2](https://github.com/ruby/ruby/commit/d9606e8ab2)). The third is the class `AbstractMethodError`, so a program that uses it raises a `NameError` ([225a6e747a](https://github.com/ruby/ruby/commit/225a6e747a)).
- `fledge ios project` writes its part of the Xcode project's XcodeGen spec, the app's target with the runtime, the extensions, and the build phase that copies Ruby into the app, to `fledge-spec.yml`, and the `project.yml` it writes includes that file. An iOS host's `project.yml` can include `fledge-spec.yml` too and hold only what the host adds, so that the host keeps building when a later fledge changes its part; see [ios](docs/reference/fledge-kdl.md#ios). A host's `project.yml` that copies all of fledge's template still builds as before. The `@@LDFLAGS@@` mark fills in a YAML list of the linker's flags, where it filled in one string, so that XcodeGen adds the flags of a host's list after fledge's. fledge refuses a host that holds a `fledge-spec.yml`, and a host's `project.yml` that includes `fledge-spec.yml` but gives a single value, or a key ending in `:REPLACE`, where `fledge-spec.yml` has a list or a mapping, such as `OTHER_LDFLAGS: -ObjC`, since XcodeGen would leave out fledge's.
- `fledge android project` writes its part of the app module's build, the app's identity, the runtime's AAR, the task that stores the app as `fledge.zip`, and the packaging of native libraries, to `fledge.gradle`, and the `build.gradle` it writes applies that file after the Android Gradle plugin. An Android host's `build.gradle` can apply `fledge.gradle` too and hold only what the host adds; see [android](docs/reference/fledge-kdl.md#android). A host's `build.gradle` that copies all of fledge's template still builds as before. fledge refuses a host that holds a `fledge.gradle`, and a `build.gradle` that sets `useLegacyPackaging = false` after applying `fledge.gradle`.
- MSYS2's packages 2026-12-10, from 2026-12-08.
- Gradle 9.9.4, from 9.9.3.

## [0.19.1] - 2026-12-10

### Changed

- manylinux_2_28 2026.12.09-1, from 2026.12.08-1.

### Fixed

- `fledge --help`, and the usage a usage error prints, work under a locale that is not UTF-8 (`LANG=C`, say); they stopped with `invalid byte sequence in US-ASCII`.

## [0.19.0] - 2026-12-09

### Added

- Each release includes `fledge-VERSION-licensing.md`, the page that lists what ships inside an app built with that release and what its licenses ask of you, written from the runtimes the release includes.
- `docs/reference/fledge-kdl.schema.kdl`, the schema of `fledge.kdl` in KDL Schema 1.0.0, which a tool can check a project's `fledge.kdl` against.

### Changed

- A runtime holds no version of Fledge's, so that one runtime can ship in several releases: an app's `notices/NOTICES.txt` and `notices/sbom.spdx.json` list the Fledge commit that built its runtime where they listed a Fledge version, and list each source bundle's address with `VERSION` in it, the version on the first line of the app's `fledge.cfg`; a runtime archive unpacks into `fledge-runtime-PLATFORM/`, and a source bundle into `fledge-runtime-PLATFORM-lgpl-sources/`; and `FledgeRuby.framework` in an iOS app takes Ruby's version as its bundle version, where it took Fledge's.
- **Breaking:** The runtimes for Windows, on x64 and on ARM64, carry Ruby that Fledge builds from Ruby's source, the snapshot of Ruby's master of 2026-11-30 (`9edafa91ca`) that every other runtime carries, where they carried RubyInstaller's build of Ruby's master of 2026-11-10. They hold the fixes for Ruby's security advisory of 2026-11-18. Their Ruby is Ruby as Ruby's MinGW build makes it: `RubyInstaller` and `Win32::DllDirectory` are not defined, its library and gem folders are named `4.1.0+7`, where they were `4.1.0+6`, the C API's `rb_len_t` is `long`, 4 bytes, where RubyInstaller's build made it 8, and Integer arithmetic uses no GMP, so a Windows app ships no `libgmp-10.dll` and no LGPL library. A gem's extension compiled for RubyInstaller's Ruby must be compiled again, which `fledge build` does. A gem that links OpenSSL, such as Puma, links the OpenSSL the runtime carries, and needs no OpenSSL DLL from MSYS2.
- **Breaking:** The AppImage runtime at the front of a Linux app's AppImage links libfuse 3.18.3, from 3.15.0, as libfuse releases it, without the patch AppImage's build applies to it, so it mounts the app only with FUSE 3's `fusermount3`, which it runs from `/usr/bin` or else finds on `PATH`, and no longer with FUSE 2's `fusermount`. The people who run your AppImage need FUSE 3 (on Debian and Ubuntu, the `fuse3` package). On a computer without it, the AppImage prints `Cannot mount AppImage, please check your FUSE setup.` and starts the app only when the person passes `--appimage-extract-and-run` or sets `APPIMAGE_EXTRACT_AND_RUN`.
- libffi 3.8.3, from 3.8.2.
- zlib 1.4, from 1.3.2.
- Mozilla's CA certificates 2026-12-03, from 2026-03-19, in every runtime. The bundle drops 36 roots, among them DigiCert Global Root CA, DigiCert High Assurance EV Root CA, DigiCert Assured ID Root CA, three Entrust roots, the four AffirmTrust roots, four QuoVadis roots, and GTS Root R2, so an app no longer trusts a server whose certificate chain ends at one of them, and its TLS connection to that server fails verification. It adds four roots, two of SECOM's and two of Telia's, so an app trusts a server whose chain ends at one of them. A chain that ends at a root the bundle keeps, such as DigiCert Global Root G2 or ISRG Root X1, verifies as before.
- Rust 1.100.1, from 1.99.1.
- MSYS2's packages 2026-12-08, from 2026-12-05.
- A Windows app's `notices/NOTICES.txt` carries MSYS2's BSD-3-Clause notice for `libz-1.dll` and `libffi-8.dll`, beside zlib's and libffi's.
- manylinux_2_28 2026.12.08-1, from 2026.11.21-1.
- llvm-mingw 20261202, from 20261020.
- llvm-readobj 23.1.7, from 23.1.4.

### Removed

- An app's Ruby on macOS and glibc Linux no longer reads `JDX_RUBY_SSL_CERT_FILE` and `JDX_RUBY_SSL_CERT_DIR`, the variables jdx/ruby's Ruby reads to find CA certificates. Set `SSL_CERT_FILE` or `SSL_CERT_DIR` instead, which every Ruby reads.

### Fixed

- `fledge build` refuses a value on the `msix` node of `fledge.kdl`'s `windows` node, such as `msix 1 2 publisher="CN=X"`, which it read and ignored. The node takes properties and braces only.
- `fledge build` refuses an `icon` path in `fledge.kdl` that leaves the project, such as `icon "../art/icon"` or `icon "/art/icon"`, on the project or on a `program`, and names the node and the value; it accepted one, as it refuses a `program` path that leaves the project.
- `fledge ios project` writes the project of an app whose gems build only a library that their Ruby opens by its path, such as sassc's libsass, and no extension of Ruby's, where it failed with Apple's `libtool` printing its usage.
- A Mac app whose program starts AppKit's run loop finishes launching when it is opened with a document, by a double-click or `open -a`; it waited for an event that never came, and its application delegate never heard that it had finished launching.
- `fledge build` refuses a path in `fledge.kdl` that holds a NUL character (`\u{0}`), such as `icon "art\u{0}icon"` or `program "bin\u{0}cli"`, and names the node, where it stopped with a Ruby `ArgumentError`.
- An app leaves `.bundle`, `vendor/bundle`, and `vendor/cache` out of a gem from git, or from a folder outside the project, as it leaves them out of the project; 0.18.0 shipped the installed bundle, the cached gems, and the Bundler settings that a developer's `bundle install --path vendor/bundle` or `bundle cache` left in such a gem's folder.

### Security

- A Linux app's AppImage starts with AppImage's runtime as Fledge builds it from the source of AppImage's release 20251108, where it was AppImage's own build of that release: it links squashfuse 0.6.5 in place of 0.5.2, which fixes GHSA-jg98-58rj-3mcc, out-of-bounds reads and a division by zero on a malformed SquashFS image; zlib 1.4 in place of 1.3.1, which fixes CVE-2026-27171 and CVE-2026-85091; and Alpine 3.24's musl 1.2.6, with Alpine's fixes for CVE-2026-6042, CVE-2026-40200, and CVE-2026-107891.

## [0.18.0] - 2026-12-08

### Added

- `fledge.kdl`'s `allow-unsigned=` on the `windows` node's `msix`, `#true` by default: set it to `#false` for an `.msix` that you sign after the build or that the Microsoft Store signs, so that its `Publisher` is its `publisher=` as it stands, with no OID.
- Each release attaches the example apps, built and delivered by CI: for a desktop platform, the archive and installers `fledge build` makes, for Android a debug-signed APK, and for iOS the Xcode project, archived, to sign with your team, all named `fledge-example-NAME-VERSION-PLATFORM`.
- `fledge.kdl`'s `dependency` nodes in the `windows` node's `msix`, the framework packages an app's `.msix` depends on, such as Microsoft's Windows App Runtime for an app that draws with WinUI 3: each gives the package's name, `publisher=`, and `min-version=`, and `fledge build` writes a `PackageDependency` for it into the package's manifest, so the Store or App Installer installs the framework with the app. The setup program, the `.zip`, and the other installers ignore it.
- `fledge.kdl`'s `deb-depends` in the `linux` node, the packages a `.deb` depends on for the libraries an app's own Ruby opens, such as `libgtk-4-1` for GTK 4 opened with Fiddle, which no compiled file names, so `system-libraries` cannot list them: each is written as Debian Policy 7.1 writes a relationship, and goes into `Depends` after what the build found. An AppImage and a `.tar.gz` ignore it.
- `fledge ios run [PATH]` and `fledge android run [PATH]` run a program, such as Minitest's or RSpec's runner, inside the phone's app in place of its own program, or the app's own program when PATH is left out: they write the project into `dist/test`, build it with `xcodebuild` or Gradle, run it on the booted Simulator or adb's device (or `--device`), print what it prints, and exit with its exit status. `examples/basket` has Minitest tests of its list and on-device tests of its screen.
- `fledge.kdl`'s `system-typelibs` in the `linux` node, the GObject introspection typelibs an app's gems load from the Linux distribution by namespace and version, such as `Gtk-4.0` for ruby-gnome's gtk4: started on a computer that lacks one, or a typelib it needs, the app names it and exits with status 72 before Ruby starts, where it stopped with Ruby's `GObjectIntrospection::RepositoryError` from inside the gem. A `.deb` depends on each one's `gir1.2-` package.
- `fledge.kdl`'s `carried-libraries` in the `macos` node, for a gem that links a library from the developer's Mac, such as one Homebrew installed: `fledge build` copies each library listed from where the gem's files find it into the app's `lib/carried`, points the files that need it at the copy, and refuses a library that one of them needs and the list leaves out, one for another processor or a newer macOS than the app's, and one listed that nothing needs. Without the node, the refusal of such a gem names it.
- An app's Ruby can draw its screen with each phone's own widgets, from the main thread, where every phone app's Ruby runs: on iOS its own Ruby reaches UIKit through the Objective-C runtime with `fiddle`, as under `ruby` on a Mac, and on Android its own Ruby reaches Android's views through Java with `fiddle`. `examples/basket` is such an app, a shopping list written only in Ruby, whose `lib/basket/objc.rb` is its bridge to UIKit on iOS and to AppKit on a Mac, where it draws a window and a menu bar by Apple's guidelines, `lib/basket/android/` its Android one, and `lib/basket/gtk.rb` its calls into GTK 4 and libadwaita on Linux, where its Ruby opens both by soname with `fiddle` and `fledge.kdl` names neither, and `lib/basket/win32.rb` its calls into Windows' user32 and comctl32, where its Ruby asks for Common Controls 6 and each monitor's scale itself and `fledge.kdl` names neither.
- `FledgeRuby.startAppOnMainThread` in the Android embedding API's Java.
- `fledge.kdl`'s `host-libraries` in the `android` node, the native libraries an app's host adds through its own Gradle dependencies, such as `libSDL3.so` from an AAR: `fledge android project` accepts a gem's library that needs one, refuses one listed that nothing needs, and names the node when it refuses a library of such a name.

### Changed

- **Breaking:** `fledge build` checks each runtime against the SHA-256 that the `SHA256SUMS` of its own version's GitHub release lists, where it checked against SHA-256s its gem carried. It reads that file from GitHub the first time it needs it, with `FLEDGE_RUNTIME_MIRROR` set too, and keeps it in its cache as `vVERSION/SHA256SUMS`, so a build with the runtime cached reads neither from the network. A runtime in `FLEDGE_RUNTIME_DIR` is checked the same way, and with `FLEDGE_RUNTIME_DIR_UNCHECKED` set is used unchecked, reading nothing from GitHub; a Fledge whose version has no release fails the build without it, where it used the runtime unchecked.
- Each release's `SHA256SUMS` lists every file the release publishes, the gem and the example apps among them, where it listed the runtimes alone, and the release's notes are its entries from this changelog.
- `docs/reference/licensing.md` names Fledge's version in its first sentence, and `VERSION` in a component's version or a release file's name below it.
- An `.msix` package that `fledge build` writes installs only on Windows 11 and later, where its manifest allowed Windows 10 1809 and later. `fledge --help` and the message for a computer without `tar` say Windows 11, where they said Windows 10.
- **Breaking:** `fledge ios project` and `fledge android project` write a phone's project, where `fledge build ios` and `fledge build android` wrote it. `fledge build` builds this computer's app alone and reads `ios` or `android` as a folder's name, which needed `./ios` before; with no such folder, it names the phone's command and exits with status 2.
- **Breaking:** fledge reads a project's configuration from `fledge.kdl`, a [KDL 2](https://kdl.dev) document, where it read `fledge.yml`, a YAML mapping. Every key is a node of the same name with hyphens for underscores, such as `long-description "..."` and `build-tools #true`, its value after the name; a list's values go on one line, such as `installers dmg nsis`; each of `programs` is a `program` node, such as `program "bin/cli" name="cli"`; each of `file_associations` a `file-association` node, its lists in braces; `macos`, `linux`, `windows`, `ios`, and `android` hold their keys in braces; and `windows`' `msix_` keys are an `msix` node's `name=`, `publisher=`, and `allow-unsigned=`, with a `dependency` node for each framework package. A refusal names the node by its path, such as `fledge.kdl: linux: deb-changelog must name a file in the project`. A project whose root holds a `fledge.yml` is refused, naming the file, so that its settings are not quietly ignored.
- **Breaking:** fledge depends on the `kdl` gem, 2.2, which reads `fledge.kdl`, and through it on `bigdecimal` 3.1, a C extension, so installing Fledge needs a C compiler.
- **Breaking:** `fledge -V` prints the version, and `fledge -v` and `fledge -?` are usage errors: print the version with `-V` or `--version`, and the help with `-h` or `--help`.
- A bare `fledge` prints its help to standard error, where it printed a short usage, and still exits with status 2; `-h` and `--help` print the help after a command too, such as `fledge build --help`, wherever they come before `--`.
- **Breaking:** A phone app's Ruby runs on the main thread, the thread the app's process started on, as a program does under `ruby main.rb`, whatever the app's `kind`, where it ran on a thread of its own: `Thread.main` is the process's main thread, Fledge's host shows no screen of its own, an iOS app ends when its program does, and on an iPhone, iOS ends a program that has not called `UIApplicationMain` within 20 seconds of its launch, as it ends any app. Every iOS app's main thread has a 64 MB stack; an Android app's Ruby has the main thread's 8 MB, where it had 64 MB. A host's copy of `Host/main.m` or `MainActivity.java` from 0.17.0 keeps Ruby on a thread of its own: take the template's.
- **Breaking:** `fledge android run` reads the line with a program's exit status from the tag of the app's identifier and `.host`, where the Android host logged it under the identifier, so that nothing a program prints can pass for it: a host's copy of `MainActivity.java` from 0.17.0 logs it under the identifier, which `fledge android run` no longer reads, so take the template's.
- `fledge build` warns when a compiled gem's gemspec lists extensions and its build left no shared library, as when an `extconf.rb` skips itself and exits 0 for a missing library, naming the gem; the app still builds, as under `bundle exec`.
- `fledge build`'s refusal of a compiled file that needs several libraries nothing provides is one entry naming the gem and the file once, then the libraries, not one line for each, on every system.
- From a gem from git, or from a folder outside the project, `fledge build` leaves out of the app what no gem loads: a CMake build tree (a folder that holds `CMakeCache.txt`), such as the one Lota's build leaves in `ext/lota/build`, and a folder that holds a `CACHEDIR.TAG`, but for a shared library in either that the gem's compiled files or its Ruby may load; and, on Linux, a copy of a library the gem's compiled files load, that is, a file of the same name elsewhere in the gem's folder, such as one a dependency's build leaves beside the library it installed, where the compiled file's run path leads to the other. Every other file of the gem's folder ships, whether its gemspec lists it or not, since under `bundle exec` the gem's Ruby can read it. A gem from a server leaves its build's CMake build tree out of the app the same way.
- `fledge build` compiles a gem from git or from a folder without the CMake build trees its folder holds, which CMake refuses to configure anywhere but where it made them, so a gem you built in its own folder compiles for the app too. A path gem inside the project still ships every file its build left.
- An app's `notices/NOTICES.txt` is headed "The Fledge runtime in this app", not "Third-party software in this app", and says that the app's own code and gems are not listed.
- A gem refused because it does not run on the runtime's Ruby names the way out: re-lock it with `bundle update` on that Ruby.
- A gem whose extension fails to compile shows its build output and a sentence naming the gem, with no Ruby backtrace of Fledge's compile script.
- On musl Linux, a gem whose compiled file needs glibc, such as onnxruntime 0.11.9's build for plain `x86_64-linux`, is refused once for that file, as built for glibc, with advice a musl developer can follow (a musl build, or `force_ruby_platform: true`), where it was refused once for each glibc library, each time advising to list it in the `linux` node's `system-libraries`.
- `fledge build` takes a `Gemfile.lock` that locks the Mac only under another Darwin version, such as `arm64-darwin-24`, as `bundle exec` does, and the macOS app ships it with its Ruby's own platform added; it refused it before.
- **Breaking:** A gem that arrives precompiled for a Ruby 4.1 of another ABI version than the runtime's `4.1.0+7`, such as one built for 4.1.0-preview1's `4.1.0+5`, stops an app on macOS, glibc Linux, iOS, or Android when it requires the gem's compiled file, with Ruby's `incompatible ABI version of binary`, as `ruby main.rb` does on that Ruby, since those runtimes carry a snapshot of Ruby's master (see Security). Compile the gem from its source instead, by locking its `ruby` platform. For the same reason, `fledge build` refuses a `Gemfile` whose `ruby` asks for `4.1.0-preview1` on those platforms, where their Ruby is `4.1.0.dev` (`Gem.ruby_version`).
- **Breaking:** A macOS app needs macOS 26 or newer, where it needed macOS 14: its Ruby is built for macOS 26, its launcher and `bin/ruby` are built for it, a windowed app's `Info.plist` names it as `LSMinimumSystemVersion`, and gems are compiled for it. A compiled gem or carried library built for macOS 26 or older is no longer refused.
- **Breaking:** The `arm64-darwin` runtime's Ruby is built by Fledge from Ruby's source, in place of rv-ruby's build: `RUBY_PLATFORM` is `arm64-darwin25`, where it was `arm64-darwin23`; its openssl, zlib, and fiddle extensions carry OpenSSL 3.5.10, zlib 1.3.2, and libffi 3.8.2, where they carried OpenSSL 3.6.2 and used macOS's zlib and libffi; an app trusts macOS's own `/etc/ssl/cert.pem`, and the certificates it carries only where that file is missing; and it holds the bundled gem win32-registry, as Ruby's own install does, so `require "win32/registry"` raises `Fiddle::DLError`, since only Windows has the DLLs it opens, where it raised `LoadError`.
- The iOS and Android runtimes hold the bundled gem win32-registry, as the desktop runtimes and Ruby's own install do, so `require "win32/registry"` in a phone app raises `Fiddle::DLError`, as under `ruby main.rb` on a Mac or Linux, where it raised `LoadError`.
- **Breaking:** `fledge android project` refuses every app whose `build.gradle` sets `useLegacyPackaging = false` or sets none, not only an app with a gem's C or C++ extension, since Ruby's own extensions and encodings are now native libraries the package installer must extract.
- The Android runtime's Ruby is a shared library, `libfledgeruby.so`, with each extension of Ruby's standard library and bundled gems, and each encoding table, a native library of its own in `FledgeRuby.aar`, which an app's Ruby loads from the path a desktop's has it, so `$LOADED_FEATURES` and `RbConfig::CONFIG["archdir"]` are as under `ruby main.rb`, and `RbConfig::CONFIG["libdir"]` holds `libfledgeruby.so`, as a shared Ruby's install puts it there; OpenSSL, libyaml, and libffi are in `openssl.so`, `psych.so`, and `fiddle.so`, no longer in `libfledgeruby.so`.
- The iOS runtime's Ruby is a dynamic framework, `FledgeRuby.framework`, which an iOS app embeds, with each extension of Ruby's standard library and bundled gems, and each encoding table, a framework of its own that the app's Ruby loads from the path a desktop's has it, so `$LOADED_FEATURES` and `RbConfig::CONFIG["archdir"]` are as under `ruby main.rb`, and Ruby's library is at `libdir/LIBRUBY_SO`, as a link to its framework; OpenSSL, libyaml, and libffi are in the `openssl`, `psych`, and `fiddle` extensions, and the `openssl` extension's framework carries OpenSSL's privacy manifest. For `examples/hello` that is 99 frameworks, 6.7 MB more in the app (59.0 to 65.8 MB, unsigned), and a `fledge ios project` that takes about as long as before, since the runtime holds each extension's XCFramework index.
- **Breaking:** `fledge ios project` refuses a host's `project.yml` that links `FledgeRuby.xcframework` without embedding it, since the app would stop as it starts; Fledge's template embeds it.
- On iOS, RubyGems keeps a gem's compiled extension under `extensions/arm64-darwin/4.1.0+7/`, as on a Mac, where it was `4.1.0+5-static/`.
- On Android, RubyGems keeps a gem's compiled extension under `extensions/PLATFORM/4.1.0+7/`, as on a desktop Linux, where it was `4.1.0+5-static/`.
- The `x86_64-linux` and `aarch64-linux` runtimes' Ruby is built by Fledge from Ruby's source, in manylinux_2_28, in place of rv-ruby's build, so their openssl, zlib, and fiddle extensions carry OpenSSL 3.5.10, zlib 1.3.2, and libffi 3.8.2 (rv-ruby's carried OpenSSL 3.6.2, zlib 1.3.2, and libffi 3.5.2), and no file of the runtime needs a glibc newer than 2.28; and they hold the bundled gem win32-registry, as Ruby's own install does, so `require "win32/registry"` raises `Fiddle::DLError`, since only Windows has the DLLs it opens, where it raised `LoadError`.
- A glibc Linux app (`x86_64-linux`, `aarch64-linux`) runs on glibc 2.28 or newer, such as RHEL 8, Debian 10, and Ubuntu 20.04, where it needed 2.39.
- A gem compiled on a Linux whose glibc is newer than 2.28 no longer fails `fledge build`: the build warns that the app needs that glibc, and the app's `.deb` depends on it, as does a `.deb` that `fledge build --from` makes from the app, which reads it from a comment line in the app's `fledge.cfg` and needs no objdump for it.
- On glibc Linux, `fledge build` also warns when a gem that arrives precompiled has a compiled file that needs a newer glibc than 2.28, naming the gem, the file, and the glibc, as it does for one it compiled; it built such an app silently, which then stopped on a Linux the runtime supports.
- A glibc Linux app trusts the computer's own CA certificates, as other Linux programs do, and the certificates it carries only on a computer with none.
- In the SBOM published beside each runtime and carried in its `notices/`, a component that another build of a runtime also has is named for what sets it apart, so each package's `SPDXID` names one component of one build: `SPDXRef-Package-openssl-musl` and `SPDXRef-Package-openssl-fledge` where both were `SPDXRef-Package-openssl`, and so for libyaml, zlib, and libffi on `x86_64-linux-musl`, GNU MP and zlib's `libz.dll` on `aarch64-mingw-ucrt`, Ruby on Windows, Fledge's mobile code, GCC's runtime on musl, and Rust's standard library.
- The macOS and glibc Linux runtimes' `NOTICES.txt` and SBOM name jdx/ruby's lookup of CA certificates, which their Ruby carries, by the jdx/ruby release it comes from, `4.1.0-preview1-1`, under the BSD-2-Clause license.
- On Windows, `fledge build` counts a DLL of the runtime's as provided only where the app's Ruby looks for it, in `ruby_builtin_dlls`, Ruby's architecture folder, and Ruby's own DLL, and refuses a gem that needs one the runtime holds only elsewhere, such as beside another gem's extension, which before built an app that stopped at `require`.
- libyaml 0.2.7, from 0.2.5.
- A Windows setup program's finish page shows a plain white bitmap down its left side, where it showed NSIS's own.
- libffi 3.8.2, from 3.5.2.
- Gradle 9.9.3, from 9.8.2.
- The musl Linux, iOS, and Android runtimes carry OpenSSL 3.5.10, from 3.6.5, in their openssl extensions and, on musl Linux, for a gem that links it, in what `fledge build` compiles against. OpenSSL no longer supports 3.6: its 1 December 2026 security fixes were for 4.1, 4.0, 3.5, and older lines, and 3.5 is its long-term support release, supported until 2030-04-08.

### Removed

- **Breaking:** `lib/fledge/config.schema.json`, the JSON Schema of `fledge.yml` for editors that run Red Hat's YAML language server. `fledge build` checks `fledge.kdl` itself, naming the node of a mistake.

### Fixed

- `fledge build --out --sign x` no longer takes `--sign` as the output folder. `fledge build`, `fledge ios project`, `fledge android project`, `fledge ios run`, and `fledge android run` refuse a separate value that starts with a dash (for `-o`/`--out`, `--sign`, `--sign-command`, `--notarize`, `--from`, and `-d`/`--device`) as a flag typed without its value, as the Usage spec reads it, and the message says which flag lacks its value. Write a value that starts with a dash after `=`, as in `--out=./-x`.
- A phone's project with no `identifier` suggests `io.github.OWNER.App`, from the gemspec's GitHub homepage, as a windowed app's message does, where it suggested only `com.example.App`. Both suggest an identifier that Android, iOS, and a Linux desktop all take: each part keeps only ASCII letters and digits and starts with a letter, so a hyphen is dropped (`my-org` gives `io.github.myorg`), and an owner with no letter first gives `com.example.App`.
- A `.deb`'s version for a prerelease keeps the prerelease as `version` spells it, after a tilde, so that `"2.10.3-beta.1"` is `2.10.3~beta.1`, which `dpkg` sorts before `2.10.3`, where it was `2.10.3~pre.beta.1`.
- What a Gemfile or a gemspec prints, with `puts` or a program it starts, no longer reaches `fledge build`'s standard output, which holds only the paths it prints: it goes to standard error.
- An ARM64 Windows app whose gem needs OpenGL (`opengl32.dll`, `glu32.dll`) is no longer refused: Windows 11 for ARM64 has both.
- `fledge build` writes an AppImage when `SOURCE_DATE_EPOCH` is set, as `mksquashfs` refused it beside the file system time Fledge set; `mksquashfs` then takes the image's times from the variable.
- On iOS and Android, the last lines a program writes before it ends reach the log, and `fledge ios run` and `fledge android run` print them: a windowed app, or any host that ends the process as the program returns, could lose them, so a run's output could end before its test summary.
- An iPhone app launched with `xcrun devicectl device process launch --console` shows the lines its Ruby prints on that console, as it did only when the launch also set `OS_ACTIVITY_DT_MODE`: the forwarding to the log keeps a copy of each stream a tool holds and writes each line to it too.
- On Android and iOS, a NUL byte in an app's output no longer cuts the log entry short: the whole line reaches the log, the NUL as the two bytes `0xC0 0x80` on Android, as CPython's Android streams write it, and as U+2400 on iOS, whose log drops an entry of bytes that are no UTF-8.
- A `.tar.gz` app records owner id 0 and group id 0 with no names, not the numeric ids and names of the account that built it.
- A build with Bundler's `only` setting (`BUNDLE_ONLY`, `bundle config only`) ships only those groups' gems, and the app's `.bundle/config` now carries `BUNDLE_ONLY` too, so the app sets up the groups it shipped instead of stopping at a missing gem.
- When `Gemfile.lock` has an empty `CHECKSUMS` entry for a gem that `vendor/cache` has no file of, such as the default gem a preview Ruby ships ahead of every gem server, `fledge build` says to pin the gem to a released version, not to hash a file that does not exist.
- On macOS and Linux, glibc and musl, a gem whose extension links OpenSSL or libyaml, such as Puma, compiles against the OpenSSL and libyaml the runtime's Ruby was built with, which the runtime now carries for `fledge build` and no app holds: it links them in, so it is no longer refused for the computer's `libssl.so.3` or Homebrew's `libssl.dylib`, no longer builds without TLS where the computer has no OpenSSL headers, and needs no `libssl-dev`, Homebrew, or `fledge.kdl` node.
- A gem `fledge build` compiles no longer links what the Ruby running `fledge build` added to `PKG_CONFIG_PATH`, as jdx/ruby, mise's default Ruby, adds its own static OpenSSL there, so what a gem links no longer depends on which Ruby ran the build.
- `fledge build` takes a gemspec that needs what the `Gemfile` defined before its `gemspec` line, such as a `Gemfile` that requires `lib/my_cool_app/version` for a gemspec that names `MyCoolApp::VERSION`, as `bundle exec` does; before, it refused it with "Ruby can't evaluate".
- `fledge build` reads a project's gemspec as `bundle exec` does, after the `Gemfile` and from the gemspec's own folder, so a folder whose gemspec needs what the `Gemfile` defined builds the one program it names, with its version, and a gemspec that loads a file by a path from its folder no longer stops the build with Ruby's `LoadError`.
- An app loads the project's files that its gemspec loads with `load`, before the program's first line, as Bundler does under `bundle exec`; before, only the files it required were loaded.
- On Windows, a gem with a Rust extension built with rb-sys binds `rb_len_t`, Ruby 4.1's type for lengths and indices, 64 bits wide as the runtime's Ruby has it, where it bound 32 and passed negative indices and returned lengths wrongly; a gem on magnus 0.9, which passes them as 32-bit, now fails to compile there instead.
- On Android, a file a gem's build writes differently for each ABI, such as data an `extconf.rb` generates for its target, is in the app where the gem's Ruby reads it, the app's own ABI's, with the `Makefile` and `mkmf.log`, as under `bundle exec`; before, the app carried none of it, and the gem raised `ENOENT` there. iOS still carries only what every slice's build wrote alike.
- An `extconf.rb` that uses RubyGems, as sassc's reads `Gem::Platform.local`, compiles for iOS and Android.
- A macOS app with `file_associations` that Finder starts with a document, by a double-click on it, a drop on the app's icon, or `open -a`, gives its program the document's path in `ARGV`, as Windows and Linux do, after any arguments it was started with; its GUI library no longer receives that first document as an Apple event, which a LibUI app, whose library has no handler for it, stalled on. Such an app waits for macOS's first event before Ruby starts, up to about a fifth of a second.
- On iOS, a library for ffi that a gem's `extconf.rb` builds with no Init function, such as sassc's libsass, is embedded as a framework at the path the gem opens.
- On Android, a gem's build that runs `strip`, as sassc's does, runs the NDK's, which reads Android's libraries.
- `fledge android project` refuses a gem whose compiled file among its files, such as a library built for desktop Linux, needs a library Android does not offer an app, naming the gem, the file, and the library, where the app built and failed on the phone.
- On Windows, a gem compiled from source against MSYS2's libffi or zlib loads in the app, as under `bundle exec`: the app's Ruby searches Ruby's architecture folder for DLLs, as RubyInstaller's start-up does, and the Windows runtimes carry the fiddle gem's `libffi-8.dll` in `ruby_builtin_dlls` too. Before, an app over ffi, and so over every gem that goes through it, or over rugged, stopped at `require` with "126: The specified module could not be found".
- An unsigned `.msix` installs with `Add-AppxPackage -Path FILE -AllowUnsigned`: its manifest's `Publisher` now ends with the OID Microsoft requires of an unsigned package, where Windows refused it before. A signed package keeps its certificate's subject.
- `fledge build` builds and ships a git or path gem whose extension needs more than its gemspec lists, as under `bundle exec`, where the build failed or refused the gem: a path gem's extension builds from its whole folder, so it finds sources the gemspec does not list, such as a vendored source tree or a git submodule's checkout; a gem with an extension has the development dependencies that `Gemfile.lock` locks installed before it builds, for an `extconf.rb` that activates one; and a compiled file that loads a library from its gem's folder, such as one a task of the gem's repository built under `tmp/`, is no longer refused for a library the gemspec does not list, and the app carries that library. A library that the gem's folder holds only as a link to a file outside the folder is still refused, since the app carries the link and not the file.
- An app whose Bundler cannot set up its gems, such as one whose `Gemfile` has moved past its `Gemfile.lock`, ends as under `bundle exec`: Ruby reports the error with where it was raised, its message, its class, and its backtrace, and the app exits with status 1. Before, it printed the message, then a line naming the app, and exited with status 70.

### Security

- The runtimes for macOS (`arm64-darwin`), glibc Linux (`x86_64-linux`, `aarch64-linux`), musl Linux (`x86_64-linux-musl`, `aarch64-linux-musl`), iOS, and Android carry Ruby 4.1.0dev, built from a snapshot of Ruby's master branch no older than commit `9edafa91ca` of 2026-11-30, where they carried Ruby 4.1.0-preview1. Every such snapshot has the fixes for the seven vulnerabilities in Ruby's regular expressions and string case conversion that [Ruby's advisory of 2026-11-18](https://www.ruby-lang.org/en/news/2026/11/18/multiple-vulnerabilities-in-regexp-and-string/) lists, which 4.1.0-preview1 lacks. In an app on any of them, `RUBY_DESCRIPTION` begins `ruby 4.1.0dev` and names the snapshot's commit, `Gem.ruby_version` is `4.1.0.dev`, Ruby's library and gems are in folders named for the snapshot's ABI version (`4.1.0+7` at `9edafa91ca`), and the bundled and default gems are the versions Ruby's master holds, such as minitest 6.1.0 and json 3.2.0 at `9edafa91ca`.
- The setup program of an app built with `windows { visual-c-runtime central }` runs the Visual C++ Redistributable it downloads only when Windows finds a valid signature on it from Microsoft Corporation. It deletes any other file without running it, and lets the person abort, retry, or install without the runtime, as when the download fails.

## [0.17.0] - 2026-11-22

### Added

- `fledge.yml`'s `windows: visual_c_runtime`, for a gem whose DLL needs Microsoft's Visual C++ runtime: `local` copies the runtime's DLLs the gems need from the building computer's System32 into the app, and `central` ships none, for computers that have the Visual C++ Redistributable; started on a computer without it, such an app names the Redistributable and Microsoft's download and exits with status 72, before Ruby starts.
- An MSIX package of an app built with `windows: visual_c_runtime: central` declares a dependency on Microsoft's Visual C++ runtime framework package, `Microsoft.VCLibs.140.00.UWPDesktop`, which the Microsoft Store installs with it.
- The setup program of an app built with `windows: visual_c_runtime: central`, on a computer that lacks a DLL of the runtime its gems need, downloads Microsoft's Visual C++ Redistributable from Microsoft's permanent link and runs it before it installs the app; if the DLL is still missing, the person chooses to abort, retry, or install without it, and a silent install aborts.
- `defines_type: true` in a `file_associations` entry, for a file type of the app's own, such as a game's `*.lota`, with its one MIME type and its extensions: a windowed Linux app carries the type's definition in `share/mime/packages`, which its `.deb` installs, so that a desktop knows such a file by its name and offers the app for it. Before, a desktop knew no such file, and the app's `MimeType` matched nothing.

### Changed

- Windows 11 is the oldest Windows Fledge names for its apps, on x64 as on ARM64, where the README named Windows 10, which Microsoft stopped supporting on 2025-10-14. Nothing in an app changes.
- **Breaking:** a runtime in `FLEDGE_RUNTIME_DIR` is checked against the SHA-256 Fledge pins for it, as a download is, and one that does not match fails the build, naming both SHA-256s; it was used unchecked. To build with a runtime you built yourself, set `FLEDGE_RUNTIME_DIR_UNCHECKED=1`. A runtime used unchecked, so, or one Fledge pins nothing for, is named on standard error.

### Fixed

- `fledge build` judges only a gem's compiled files for the app's processor, so a gem that carries a library for each of several, as raylib-bindings carries `lib/libraylib.aarch64.so` beside `lib/libraylib.x86_64.so`, is no longer refused for what another processor's file needs; and a universal Mach-O file no longer stops a macOS build with "objdump could not read".
- A gem's compiled file for another processor no longer fails the oldest-glibc or oldest-macOS check, nor stops a `.deb` build with dpkg-shlibdeps's "cannot find library"; and a gem's macOS or Windows library no longer stops a `.deb` build with "no tool on this computer reads macho files".
- `fledge build` on Windows builds an app whose gems have executables when the temporary folder's name is outside ASCII, as it is under an account named `Jürgen` or `日本`; it failed at "Writing the gems' executables".
- `fledge build` ships a gem whose executable is named outside ASCII, such as `日本`; the runtime's RubyGems 4.1 gave the name as a BINARY string, and the build failed in `JSON.generate`.
- `fledge build` on Linux and macOS ships a gem whose library needs another the gem carries under a different file name, by the name that library gives itself (its SONAME, or its `@rpath/` install name on macOS), which the system's loader answers with that library once the gem has loaded it, as raylib-bindings' raygui and physac need `libraylib.so.600` and `@rpath/libraylib.600.dylib`; it refused the gem.
- `fledge build android` refuses an app with a C or C++ extension built as a file when the project's `build.gradle` sets no `useLegacyPackaging`, naming the line to add, where it warned and built an app that raised `LoadError` at the extension's `require`: the Android Gradle plugin's default keeps the native libraries stored, as `false` does.
- `fledge build` for Windows lets a gem's DLL need any DLL that is in System32 on every Windows, as delvewheel 1.13.2 lists them for x64 and for ARM64, such as Direct2D's `d2d1.dll` and DirectWrite's `DWrite.dll`, which LibUI's DLL needs; it refused every DLL but some fifty it knew.
- `fledge build` for Windows, refusing a gem whose DLL needs Microsoft's Visual C++ runtime (`VCRUNTIME140.dll`, `MSVCP140.dll`), says that Windows does not include it and names `windows: visual_c_runtime` and a build of the gem that links it statically, where it told the developer to rebuild the gem.
- `fledge build` on Windows archives an app whose name, or the name of a file in it, is outside ASCII: Windows PowerShell's .NET writes the `.zip`, with every name in UTF-8. Windows' `tar.exe` failed to open the archive of an app named `日本語ツール` under code page 1252, crashed on such a name inside the app, and wrote one such as `Prüfung ü` in a code page Expand-Archive does not unpack it from.
- `fledge --help` says what a phone build does with a gem's extension since 0.13.0 and 0.14.0: Rust and Rakefile extensions build, and on Android an `extconf.rb` extension is a native library that needs `useLegacyPackaging = true`. It had said they were refused, and linked in.
- On iOS, and among Android's Rust and Rakefile extensions, two gems whose extensions define a function or variable of one name, or one that defines a name of the runtime's libraries such as libyaml's, each call their own definition, as on a Mac, where the app answered with the other's without a word or stopped `fledge build` with "duplicate symbol"; `fledge build` refuses, naming both, a name that two static libraries several extensions link, or one and the runtime, both define.
- A desktop app's `PATH` starts with its Ruby's bin folder, as a developer's shell has the Ruby they run, so `system("rake")`, backquotes, `ruby -S`, and `system("ruby", ...)` find the app's own Ruby and its gems' commands, the lockfile's version inside the bundle, as under `bundle exec`, where before they found nothing or the person's own Ruby; `Bundler.original_env` and `with_unbundled_env` keep that folder first too, as under `bundle exec` they keep the developer's Ruby.
- A gem Fledge compiles for a desktop app ships with its folder as `gem install` leaves it, every file its build wrote there included, so a gem whose Ruby reads a file its build wrote outside its require paths, such as generated data, finds it in the app, as under `bundle exec`; before, only those require paths and shared libraries shipped, and the app raised `ENOENT` or `LoadError`. A gem whose build leaves a build tree, objects, or a `Makefile` carries them too.
- On iOS and Android, a file a gem's build writes in the gem's folder, such as data an `extconf.rb` generates outside the require paths, is in the app where the gem's Ruby reads it, when the build wrote it alike for every target of the phone; before, a phone's app carried none of it, and the gem raised `ENOENT` or `LoadError` there. Files the targets' builds wrote differently, such as each `Makefile`, and compiled files stay out.
- An Android app runs `ruby` and its gems' commands by name, as a desktop app does: its `PATH` starts with its Ruby's bin folder, and each gem's command there, the runtime's and the lockfile's, is a link to the app's `ruby` program, which runs RubyGems' wrapper for it, and which Ruby reads in that path's place for `ruby -S`, `load`, and `ruby PATH`, where before they found nothing.

## [0.16.0] - 2026-11-20

### Added

- `fledge build android` refuses an app with a C or C++ extension built as a file when the project's `build.gradle`, such as a host's copy made before 0.13.0, sets `useLegacyPackaging = false`, and warns when it sets none: the app built, and raised `LoadError` at the extension's `require`; a host's copy needs `useLegacyPackaging = true`, as the template has had since 0.13.0.

### Changed

- A desktop app is smaller, by about 70 MB unpacked on glibc Linux, 145 MB on musl Linux, and 2 MB on macOS: the static libruby that `mkmf` links its checks against comes without its debug information, which nothing reads.

## [0.15.0] - 2026-11-20

### Added

- On iOS, a library a gem's Rakefile builds for ffi to open, as llhttp-ffi's and scrypt's do, or that the gem's package holds built for the phone, is a framework of its own, `Frameworks/fledgeffi.GEM.PATH.framework`, which the app embeds, with a link from where the gem looks for it; `fledge build ios` had refused such a gem. Other compiled files a gem's package holds are left out of an iOS app, naming each.
- On Android, a library a gem's Rakefile builds for ffi to open, as llhttp-ffi's and scrypt's do, or that the gem's package holds built for the phone, is a native library of the app's own, `libfledgeffi.GEM.PATH.so`, linked as the app starts from where the gem looks for it. One that links the NDK's shared C++ runtime, as a C++ library ffi-compiler builds does, brings `libc++_shared.so` with it, stripped, and its license in the app's `notices/libc++_shared.txt`.
- `fledge build android` refuses an app whose extension files or libraries for ffi need a library that neither Android offers every app (the NDK's public libraries for API 26), nor Fledge's runtime, nor the app carries, naming the gem, the file, and the library, as a desktop build does.

### Fixed

- A desktop app ships each shared library a gem's build wrote outside the gem's require paths, at its path, as a gem whose Rakefile builds a library for ffi leaves it (scrypt, llhttp-ffi, and rdkafka from source); the app had raised `LoadError` for it.
- A desktop build finds the runtime's own gems after the lockfile's, as `gem install` does, so a gem built by a Rakefile builds with the runtime's rake when the lockfile locks no other.
- `fledge build` judges the patch level of a Gemfile's `ruby` as the Bundler the app runs does, whichever Bundler runs `fledge build`: Bundler before 4.1 refuses a Gemfile whose first version is a prerelease, such as `ruby ">= 4.1.0.a", "< 4.2"`, on a released Ruby, and Bundler 4.1 compares no patch level; such a range had been refused on a runtime that records no `RUBY_DESCRIPTION`, where the app's Bundler accepts it.
- On iOS and Android, a gem's Rakefile can require the gems its gem depends on, each with an extension compiled for the computer that runs `fledge build`, as ffi-compiler requires ffi, which compiles there with the libffi it bundles, whatever libffi that computer offers. A library for ffi such a build leaves is checked to be built for the phone, and one the gem's package holds for macOS or a desktop's Linux, which the build left as it was, is refused.
- On Android, a C++ extension, built as a file or linked into `libfledgeext.so`, links the NDK's shared C++ runtime, which the app then carries, where it linked a static copy, so an exception, a string, or an allocation crosses between it and a C++ library it links as on a desktop: an app whose extension caught an exception such a library threw aborted. An app with no C++ is unchanged; one with C++ is about 1.4 MB larger for each ABI.
- On Android, a shared C++ library an `extconf.rb` builds with CMake links the NDK's shared C++ runtime, as the app's other C++ libraries do, unless the build sets `ANDROID_STL` itself: the NDK's toolchain file linked a static copy into it, about 3.6 MB for each ABI, and an app whose library hid that copy, as the NDK asks, aborted when its extension caught an exception the library threw.
- `fledge build` judges the compiled files a git or path gem holds as a gem, those its gemspec lists and those under its require paths, and no longer refuses a gem for a test's fixture elsewhere in its folder, which still ships. With Fledge itself in the Gemfile from git, as the README says, a desktop build had been refused for Fledge's own test fixtures. A path gem's listed files outside its require paths are now judged too.
- A phone app's `notices/NOTICES.txt` no longer calls the first of Fledge's files the program the app's user runs: it says the app's host starts Ruby through them.
- An app with Fledge itself in its Gemfile from git carries no compiled file of Fledge's: its test fixtures, Mach-O, ELF, and PE files that App Store Connect would refuse in an iOS app, are kept as text.
- Fledge's gemspec reads its version without defining `Fledge::VERSION`, so `fledge build` of a project that locks another fledge from git or a folder keeps its own version, which names the runtimes it fetches, and warns of no constant defined twice.

## [0.14.0] - 2026-11-19

### Added

- On Android, the runtime loads `libfledgeext.so`, the library of the app's gems' extensions, itself before Ruby boots, so a framework's own host need not name it; a host that does keeps working unchanged.

### Changed

- On Android, a gem's C or C++ extension that an `extconf.rb` builds ships as a native library of the app's own, `libfledgeext.FEATURE.so`, which Ruby loads from where a desktop has its file, as a desktop's Ruby does, so `$LOADED_FEATURES` names that path; it had been linked into `libfledgeext.so`. Such an extension needs the Gradle project's `useLegacyPackaging = true`, which `fledge build android` writes. `libfledgeext.so` is still in every app with a compiled extension, for a host that names it, holding whatever is still linked in, and Fledge's own `MainActivity` no longer loads it.
- The comments in an iOS project's `project.yml` and in the extensions' registration unit, which `fledge build` writes, no longer cite the deleted record of how a phone's extensions are compiled.

### Fixed

- `fledge build` judges a Gemfile's `ruby` and each gem's `required_ruby_version` by the runtime's Ruby as RubyGems and Bundler see it, `4.1.0.preview1`, and `4.1.0.dev` on Windows, where it saw `4.1.0`: a Gemfile that asks for `4.1.0-preview1` builds everywhere but Windows, and one that asks for `4.1.0`, whose app would not start, is refused. Each runtime holds its Ruby's description in `RUBY_DESCRIPTION`, which no app carries.
- When a lockfile has no checksum for the Bundler it names, `fledge build` says to run `gem install bundler -v VERSION`, then `bundle lock --add-checksums`; the `bundle install` it advised wrote no checksum when the lockfile's Bundler is the one that came with Ruby.

## [0.13.0] - 2026-11-15

### Added

- `fledge build ios` and `fledge build android` take a gem whose gemspec names a Rakefile or an `mkrf_conf` script in `extensions`, running it as RubyGems does, with the phone's `rbconfig.rb`, for each of the phone's targets; such a gem had been refused. The extensions such a build makes with mkmf, as digest-crc's Rakefile does, are linked into the app, and `require` finds each by its path in the gem's require paths. A build that leaves any other shared library, such as one for ffi, fails naming the gem and the library.
- `installers: [msix]` makes a windowed Windows app's MSIX package, `NAME-PLATFORM.msix`, with the Windows SDK's MakeAppx, for the Microsoft Store, which signs it. `fledge.yml`'s new `windows` key gives its `msix_publisher`, which it needs, and `msix_name`; its logos are `ICON-44.png`, `-50`, and `-150`. `--sign` and `--sign-command` sign it; otherwise it is unsigned.
- On Android, the runtime carries a ruby program, which `RbConfig.ruby` and `Gem.ruby` name, so `system(RbConfig.ruby, ...)`, `IO.popen`, and backquotes start Ruby as on a desktop, with the app's gems; the app's own program started so runs as the app first ran it.
- On iOS and Android, a gem with a Rust extension built with rb-sys compiles for the phone, where it was refused: Cargo builds it as a static library for each of the phone's targets, which the app links. It needs Rust and Cargo with each target's standard library (`rustup target add`).
- On iOS and Android, a gem's `extconf.rb` can require the gems its gem depends on, such as rb_sys or mini_portile2.
- The iOS runtime carries the fiddle gem, with libffi 3.5.2 compiled in, as the Android runtime does; it had been left out.
- `fledge build ios` and `fledge build android` build the ffi gem with the libffi it bundles, and link with an extension whatever its `extconf.rb` adds to the Makefile's `LOCAL_LIBS` after mkmf, as ffi's does. A build that an extension's Makefile starts gets the phone's compiler in `CC` and `CXX`, and on Android `AR` and `RANLIB`.
- On Android, the runtime's Ruby has YJIT and ZJIT, compiled with Rust 1.99.1, each off until the app enables it with `RubyVM::YJIT.enable` or `RubyVM::ZJIT.enable`, as on a desktop; neither had been defined there.
- `require "mkmf"` loads in an iOS or Android app, as on a desktop: a phone's app carries Ruby's C headers (`include/`), where mkmf aborted for want of them. An app grows by about 1.6 MB before compression.

### Changed

- **Breaking:** an app with a `Gemfile` ships the `development` and `test` groups, as `bundle exec` loads them, so a program that requires a development gem finds it; it raised `LoadError` naming the gem. Fledge itself, in your `development` group, ships too. Leave a group out with Bundler's own setting, `bundle config set --local without GROUP` or `BUNDLE_WITHOUT`, which the app's `.bundle/config` keeps. A gem of a shipped group with no build for the platform fails the build, as `bundle install` there would.
- `fledge build` compiles a gem's extension against the runtime alone, and no longer downloads the runtime's build-only companion, `fledge-runtime-VERSION-PLATFORM-dev.tar.gz`; `FLEDGE_RUNTIME_DIR` needs only the runtimes.
- In an app with a `Gemfile`, `Bundler.frozen_bundle?` and `Bundler.settings[:frozen]` are nil, as under `bundle exec`; they were true. Bundler still sets up the app's gems frozen, and a `Bundler.reset!` reads the app's frozen `.bundle/config` again.
- On iOS and Android, `$stdout.sync` is false, as under `ruby main.rb`: `$stdout` still writes each line as it prints, as Ruby writes to a terminal, and `$stdout.tty?` stays false.
- On iOS and Android, an app's `ENV` no longer holds `SSL_CERT_FILE`: as under rv-ruby's Ruby on a desktop, `require "openssl"` sets `PORTABLE_RUBY_SSL_CERT_FILE` to the runtime's CA certificates, or to the file `SSL_CERT_FILE` names, which OpenSSL then trusts, on Android too.
- On Windows, a runtime's `ruby.exe` and `rubyw.exe`, which `RbConfig.ruby` and `Gem.ruby` name, are Fledge's, built from Ruby's `main.c` against RubyInstaller's DLL, in place of RubyInstaller's: `exec RbConfig.ruby, $0, *ARGV`, and any other start of the app's own program through them, runs the app's launcher again, so the restarted app has its gems set up, the person's `RUBYOPT`, `RUBYLIB`, and `GEM_HOME` hidden from its boot, and its AppUserModelID; a Ruby the app starts has the app's ANSI code page, UTF-8, so a gem's DLL loads through ffi there under a folder named outside ASCII; and it loads DLLs as the app's Ruby does, so `digest/blake3` loads in it on x64. A script other than the app's program, or one after a Ruby option, runs as plain Ruby.
- The Android project packs native libraries compressed (`useLegacyPackaging = true`), so the installer extracts them where Android lets the app run its ruby program; an installed app takes more space. Set it to `false` to keep them stored, without a ruby program.
- The iOS and Android runtimes leave out the win32-registry gem, which only Windows can load, as the macOS and Linux runtimes' Ruby does.
- The comment that begins every `fledge.cfg` names no ADR: `# Written by fledge build VERSION for PLATFORM: what this app's program runs.`
- The comment in the entitlements a signed macOS app's code carries names no ADR; the entitlements are the same.

### Removed

- Releases no longer publish `fledge-runtime-VERSION-PLATFORM-dev.tar.gz`, the build-only companion, nor pin it in `lib/fledge/SHA256SUMS`: each desktop runtime holds what it held.

### Fixed

- In a windowed macOS app, `$LOAD_PATH` names Ruby's standard library in `Contents/Resources`, as `RbConfig` and `$LOADED_FEATURES` do; it named it through `Contents/MacOS/lib`, so `$LOAD_PATH.include?(RbConfig::CONFIG["rubylibdir"])` was false where it is true under `ruby`.
- A download of a runtime or a gem that slows below 10 kB a second for 30 seconds is given up and tried again, as one that breaks off is; it could hang the build for as long as the server trickled. A download still going after 15 seconds says how far it got every 15 seconds.
- Builds running at once that need one runtime or gem download it once: the others wait for it, saying so, where they could write over each other's download and fail. The cache keeps an empty `.lock` file beside each file it downloads.
- On Android, closing a descriptor two `Dir`s hold, as `Dir.for_fd` on another `Dir`'s descriptor does, raises `Errno::EBADF` as on Linux, where bionic's fdsan ended the app. Fledge's Ruby has fdsan warn once in logcat, the level of Android 10, for the whole process, unless the app set a lower one.
- On Windows, in an app with a `Gemfile`, a variable of Bundler's spelled in another case, such as `Path` as Windows spells it, keeps that spelling in `ENV`, and `Bundler.original_env` is the same after a restart; a restart lost a person's `bundle_gemfile` from it. The app's own `BUNDLE_GEMFILE` keeps Bundler's spelling, so that a Ruby the app starts sets up the app's Gemfile, never one the person's own Bundler settings name.
- In an app with a `Gemfile`, `defined?(Psych)` is false until something loads Psych, as under `bundle exec`: Bundler takes the app's settings from the environment as it sets the app up, instead of reading its `.bundle/config` with RubyGems' YAML serializer, which defined a hollow `Psych` module.
- A desktop app carries the library mkmf links its test programs against, a static `libruby` on macOS and Linux and the import library of Ruby's DLL on Windows, so `have_func`, `have_library`, and `try_link` in an app's own running code work where a compiler is; they raised "The compiler failed to generate an executable file".
- An app with a gemspec loads the project's files that its gemspec requires before the program's first line, as Bundler does under `bundle exec`, so `MyCoolApp::VERSION` from `bundle gem`'s `lib/my_cool_app/version.rb` is defined from the start; it raised `NameError` until the program required the file.
- On Windows, `RubyInstaller` is defined in an app, as under `ruby.exe`, so a gem that tests `defined?(RubyInstaller)` takes the same branch: mysql2 0.5.6 loaded `libmysql.dll` by bare name instead, and could abort. `Win32` is defined too, and `$LOADED_FEATURES` lists the files and encodings RubyInstaller's start-up loads under `ruby.exe`, none of whose start-up runs.
- On iOS, Ruby's `[BUG]` crash report lists the C frames, as on macOS.
- On iOS and Android, a gem from git with an extension compiles; its build failed with `Errno::ENOENT` before it began.
- On iOS and Android, a gem whose Ruby loads its extension by its path, with `require_relative "name/name"` as `bundle gem --ext` wrote it from Bundler 2.2.0 to 4.0.0, finds it: `fledge build` puts a Ruby file that requires the linked extension where a desktop has the extension's file. It failed with a `LoadError`.
- On iOS and Android, a gem that requires its extension by the path of its file, with `.so` or `.bundle` (`require File.join(__dir__, "name.bundle")`), or by `.bundle` on iOS, finds the extension linked into the app, and so does a `require_relative` of an extension a Rakefile built; each failed with a `LoadError`.
- On iOS and Android, a require of a bundled gem's extension before its gem is active, such as `require "racc/cparse"`, activates the gem and loads the extension as on a desktop; it failed with a `LoadError`.
- On Windows, an app runs with UTF-8 as its ANSI code page, which its manifest declares, so a gem that opens a file or DLL through a Windows `A` function works when the app is installed under a folder named outside ASCII: a gem whose DLL ffi loads, such as libusb, failed to load there. In a windowed app `Encoding.find("locale")` is UTF-8 where `rubyw.exe` gives the system's code page; `doc/differences_from_ruby.md` says what else differs.
- On iOS and Android, a gem's `extconf.rb` no longer finds this computer's libraries through pkg-config, which gave the ffi gem a Mac's libffi for the Simulator; `PKG_CONFIG` is `false` in a phone's build, and a gem's `--with-pkg-config` option still names one.
- On iOS and Android, a gem whose `extconf.rb` writes `extconf.h` with `create_header`, as many do, has its extension's Init function renamed as Fledge registers it, so the app links on iOS and starts on Android; it failed with an undefined `Init_fledge_N` symbol.
- On iOS and Android, a phone's app has the prism gem, so `require "prism"` works, and so does requiring irb, minitest, rbs, rdoc, repl_type_completor, or typeprof: each bundled gem's extension keeps every symbol but its Init function to itself, so prism's own libprism no longer collides with libruby's.
- On Windows, `fledge build` compiles gems in a work folder named by its long names when `TMP` names the user folder by its 8.3 short name (`C:\Users\RUNNER~1`), so a gem whose build escapes a path for a shell, as nokogiri's through mini_portile2 does, compiles. It failed with "a gem's extension did not compile".
- On iOS and Android, `require "bigdecimal"` activates the bigdecimal gem and loads its Ruby, as on a desktop, so `BigDecimal#sqrt`, `#power`, `#**`, and `BigMath` are there; the same holds for nkf, and for fiddle on Android.
- On iOS and Android, `$0 =` and `Process.setproctitle` set the app's process title that `ps` shows, as on a desktop, at the length a desktop allows; they changed only `$0`.
- On Android, `Process.egid=`, `Process.gid=`, `Process.groups=`, `Process.initgroups`, and the group and user ID changes of `Process::GID`, `Process::UID`, and `Process::Sys` answer as Linux answers a process that may not change its IDs, succeeding for the app's own ID and raising `Errno::EPERM` for any other, instead of ending the app, which Android's seccomp filter stops for those calls; and `Process.uid=` sets the user ID as on Linux instead of ending it.
- On iOS, `File::Stat#readable?`, `#writable?`, `#executable?`, and `#grpowned?` answer for a file of another group, as `File.readable?` does, instead of raising `ArgumentError` (malloc: possible integer overflow).
- On Android, `fork`, `Process.fork`, `Process.daemon`, and `IO.popen("-")` run the child, which ended in Ruby's `[BUG]` handler (`pthread_rwlock_unlock`: EPERM).
- On Android, `Thread#name=` on a thread that has ended names it, instead of aborting the app.
- On musl Linux, `Thread#name=` on a thread that has ended names it, instead of crashing the app with a segmentation fault.
- On Android, `Process.maxgroups=` sets the most group IDs Ruby asks for, as on Linux, instead of raising `NotImplementedError`.
- On Android, `File.umask` and the `umask:` option of `Process.spawn`, `exec`, and `system` keep a mask's permission bits, as Linux does, instead of aborting the app for a mask with other bits set, such as `umask: -1`.
- On Android, `Dir.glob` and `Dir[]` with `base:` a `Dir` opened by a relative path find what they find on Linux, where they found nothing.
- On musl Linux, iOS, and Android, `require "io/nonblock"` activates the io-nonblock default gem, so `Gem.loaded_specs` has it, as on a desktop, and every default gem's specification lists the files a desktop's does.

## [0.12.0] - 2026-11-12

### Changed

- **Breaking:** the runtimes carry Ruby 4.1.0-preview1 in place of Ruby 4.0.9, so `fledge build` needs Ruby 4.1 to run it, and an app gets Ruby 4.1's standard library, default gems, and bundled gems (prism, tsort, and win32-registry join them; net-ftp and net-pop leave).
- Windows runs Ruby's main branch of 2026-11-10 (`ruby 4.1.0dev`, `0e25874222`, in folders named `4.1.0+6`), from RubyInstaller's head build, since RubyInstaller builds no preview, and every other platform runs 4.1.0-preview1 (in folders named `4.1.0+5`): rv-ruby release `20261023`'s builds on macOS and glibc Linux, and Ruby's source on musl Linux, iOS, and Android.
- The Windows runtimes add the `libz-1.dll` (zlib 1.4) that build's `zlib.so` needs and, on x64, the `libgcc_s_seh-1.dll` its `digest/blake3.so` needs, from MSYS2's packages, and the launcher finds the second in `ruby\bin\ruby_builtin_dlls`.
- On iOS and Android, the prism gem is left out for now, so in a phone's app `require "prism"` fails, and so does requiring a bundled gem that depends on it: irb, minitest, rbs, rdoc, repl_type_completor, or typeprof.

### Removed

- **Breaking:** Ruby 4.0. No runtime carries it, and the gem needs Ruby 4.1 or newer.

### Fixed

- An app whose `Gemfile.lock` names another Bundler under `BUNDLED WITH` than the runtime's runs with that Bundler, as `bundle exec` does: `fledge build` ships it, checked against its `CHECKSUMS` entry, and refuses a lockfile without one. It ran with the runtime's Bundler.

## [0.11.0] - 2026-11-10

### Fixed

- `fledge build` takes a gem's locked source build, as Bundler does, when its precompiled build's `required_ruby_version` excludes the runtime's Ruby, instead of refusing the precompiled build.

## [0.10.0] - 2026-11-08

### Changed

- **Breaking:** `fledge build --from` on an APP it cannot use (not a folder, not built by Fledge, built by another release or for another system) exits 1, a failed build, and no longer 2, a usage error.
- The Windows setup program registers one ProgID for each extension in `file_associations`, named from the identifier and a hash of the extension, within Microsoft's limits on a ProgID; reordering or renaming entries no longer renames it. An installed app keeps its earlier `IDENTIFIER.N` entries until it is removed by hand.

## [0.9.0] - 2026-11-08

### Added

- `fledge build --sign IDENTITY --notarize PROFILE` on macOS has Apple notarize the signed app with `xcrun notarytool` and the credentials the keychain profile PROFILE holds, then staples the ticket to the disk image and the bundle before the archive is packed; a console app's folder is notarized in a zip archive. A refused app fails the build with the issues Apple's log names. `--notarize` needs `--sign` with an identity that is not ad hoc.
- `fledge build --sign-command COMMAND` on Windows signs every program and library, the uninstaller, and the setup program with your own command, run through `cmd.exe` once per file with the file's path in place of `%1` or after the command, for a certificate in a cloud or hardware service such as Azure Artifact Signing; `FLEDGE_SIGN_COMMAND` gives the command when the command line gives neither `--sign` nor `--sign-command`. A command that exits nonzero fails the build, naming the file. `--sign` and `--sign-command` together are a usage error.

## [0.8.0] - 2026-11-08

### Changed

- Fledge is now licensed under the MIT license; each app's `notices/NOTICES.txt` says so.

### Removed

- A Windows app no longer carries `notices/MODIFIED.txt`, and `fledge build` no longer reads `SOURCE_DATE_EPOCH` or fails on one that is not a whole number of seconds: Fledge's launcher is MIT, which asks for no notice of changes.

### Fixed

- `fledge build` tries a runtime's or a gem's download again after 2, 4, and 8 seconds when the server answers 408, 429, or a 5xx, or the connection fails or breaks off, saying so on its output, instead of failing the build at once; a missing file, a refused login, or a SHA-256 mismatch still fails at once, and every try is checked against its pin. A body cut short by a broken connection is now such a failure, where it was reported as a SHA-256 mismatch.
- `fledge build --sign` on macOS runs codesign again after 5, 10, 20, and 40 seconds when Apple's timestamp server does not answer ("The timestamp service is not available." or "A timestamp was expected but was not found."), instead of failing the build at once; any other codesign failure still fails at once.
- A `with` that names only `development` or `test`, such as `BUNDLE_WITH=development` or the same in the project's `.bundle/config`, no longer ships that group's gems.

## [0.7.0] - 2026-11-07

### Added

- A Windows app carries `notices/MODIFIED.txt`, which names each of its programs, says that `fledge build` changed that copy of Fledge's AGPL launcher on the date of the build (`SOURCE_DATE_EPOCH` when it is set; one that is not a whole number of seconds fails the build) by writing into it, with rcedit, the version information and icon it lists, and says where the launcher's source and those steps are. A Windows runtime's `notices/NOTICES.txt` names the file. `fledge build --from` leaves the old app's behind and writes the new app's.

### Fixed

- On macOS and Linux, an app started with an environment entry that holds no `=` and begins as a Ruby setting does, such as a bare `RUBYOPT`, which a program can pass with `execve`, runs as under `ruby` instead of hanging in its launcher.

## [0.6.0] - 2026-11-05

### Added

- `fledge build --from APP [PATH]` builds PATH's project into a copy of APP, an app the same Fledge release built for this computer, with APP's runtime, gems, `Gemfile`, and `Gemfile.lock`, and the project's own name, identity, archive, and installers, downloading, installing, and compiling nothing. A project with a `Gemfile`, `gems.rb`, or gemspec, or whose `fledge.yml` has `programs`, `linux: system_libraries`, `ios`, or `android`, is refused; an APP from another release or for another platform is a usage error. On Windows it takes the program and rcedit from APP's `build_tools`, or else from the release's runtime, which must then be in `FLEDGE_RUNTIME_DIR` or the cache.
- `fledge.yml` takes `description`, one line, `long_description`, and `homepage`, an http or https URL: the description is a Linux desktop entry's `Comment`, a `.deb`'s synopsis, and a Windows program's `Comments`; the long description is a `.deb`'s extended description; the homepage is a `.deb`'s `Homepage` and the setup program's `URLInfoAbout` and `HelpLink`. A project without them builds the same files.
- `fledge.yml` takes `license_file`, a UTF-8 file in the project: the Windows setup program shows it on a page before it installs (a silent install shows none), and a `.deb` installs it as `/usr/share/doc/PACKAGE/copyright`. `linux: deb_changelog` names a changelog a `.deb` installs as `/usr/share/doc/PACKAGE/changelog.gz`, compressed with `gzip -n -9`.
- `fledge.yml`'s `macos: build`, one to three whole numbers between periods, such as `"1.2.417"`, is a windowed Mac app's `CFBundleVersion` in place of the version's first three numbers.
- `file_associations` in `fledge.yml`: the files and folders a windowed app opens, each with a `name`, a `role` (`viewer` or `editor`), and `extensions`, `mime_types`, and `content_types`, or `folders: true`. macOS's `Info.plist` declares them as document types ranked `Alternate`; the Windows setup program adds the app to each extension's "Open with" and to every folder's menu, under `HKCU\Software\Classes`, and its uninstaller removes them; the Linux desktop entry, in the folder, the AppImage, and the `.deb`, lists their MIME types and runs the program with their paths (`%F`).
- `build_tools: true` in `fledge.yml` puts in the app what `fledge build --from` needs that a system lacks, in its `tools` folder: on Windows the runtime's launchers, rcedit, and NSIS, and on Linux AppImage's runtime. `--from` takes them from APP before it looks for a runtime, so an app with Fledge in its `Gemfile` builds from itself, on Windows too, with no runtime on the computer; the app it writes carries them only if its own `fledge.yml` sets `build_tools`.

### Changed

- The Gradle wrapper in an `fledge build android` project retries its Gradle download four times (`retries=4`, `retryBackOffMs=5000` in `gradle-wrapper.properties`) instead of failing on the first 5xx.
- A windowed Linux app takes the icon PNGs its project has, at least one of `-16`, `-32`, `-64`, `-128`, `-256`, and `-512`, instead of needing all six; `fledge build` warns on standard error naming each one missing, and the AppImage's top icon is the 256-pixel one, or else the largest.

### Fixed

- On Windows, `fledge build` writes and reads archives in folders whose names are not ASCII, such as `-o "Prüfung 日本"`, which `tar.exe` could not change into; and a tool's failure written in the console's code page is quoted instead of ending the build with a Ruby error.

## [0.5.1] - 2026-11-05

### Fixed

- On iOS and Android, each line an app's Ruby prints reaches the system log when it is printed, not when the program ends: `$stdout` is in sync mode before the program runs whenever standard output is not a terminal, as on a phone it never is, so `$stdout.sync` is true there where `ruby main.rb` in a terminal reports false.

## [0.5.0] - 2026-11-05

### Added

- `FLEDGE_RUNTIME_MIRROR` names a server to download runtimes from instead of Fledge's GitHub Release, holding the release's files at its paths, as `MIRROR/vVERSION/NAME`. Every download is checked against the SHA-256 the gem pins, a mirror that serves other bytes fails the build naming both SHA-256s, and a file the mirror lacks fails the build rather than coming from the release.
- `fledge build` writes beside the archive and each installer its SHA-256 in `FILE.sha256`, one line as `sha256sum` prints it, which `sha256sum -c` checks and a package manager's recipe names. It is not printed, so standard output is unchanged.
- `fledge.yml`'s `linux: system_libraries` lists, by soname, the libraries a project's gems load from the Linux distribution, such as `[libwebkit2gtk-4.1.so.0, libgtk-3.so.0]`. On Linux `fledge build` takes a gem whose compiled files need one, refuses one listed that no gem needs, makes a `.deb` depend on the packages that provide them (found with dpkg-shlibdeps, from dpkg-dev), and has the app's program name one the computer lacks, and exit with 72, before Ruby starts. A gem that needs a library nothing provides is still refused, and the message now names the key.
- Every app built for Linux or Windows carries, in `notices/sources/`, the source of the LGPL libraries and installer tools whose licenses ask for it, exactly as published, with how the runtime's copy was built: libxcrypt, AppImage's runtime, and libfuse on Linux (musl Linux: AppImage's runtime and libfuse), GNU MP and NSIS on Windows. `notices/NOTICES.txt` names that folder first and the release's `-lgpl-sources.tar.gz`, which stays, second, so the source goes wherever the app goes. This makes a glibc Linux runtime, and an app built with it, about 5.3 MB larger, a musl Linux one about 4.6 MB, and a Windows one about 4.0 MB.

### Changed

- **Breaking:** an app gets the Ruby that runs `fledge build`, its minor version at the patch level Fledge ships, so `fledge build` on a Ruby whose minor version has no runtime, such as a 4.1 preview, fails and says so, instead of building the app with Ruby 4.0.
- `fledge --help` says that a PATH that is a bare word Fledge reads as a platform, `ios` and `android` today and any platform a later release adds, is read as that platform, so write `./NAME` for a folder of that name; and that changing `identifier` makes a new app to each system.
- **Breaking:** a windowed program under `programs` in `fledge.yml` with no `name` takes the app's name (`name`, else the gemspec's or the folder's, camelized), not its file's, so `gui/main.rb` builds `MyGame.app` and `MyGame.exe` instead of `main.app` and `main.exe`. A console program keeps its file's name. Give the windowed program `name:` to keep the old one; a project whose windowed program would now share a name with another program fails the build, naming both.
- The schema of `fledge.yml` names itself by the release's tag, `https://raw.githubusercontent.com/setdef/Fledge/vX.Y.Z/lib/fledge/config.schema.json`, not by `trunk`, and that is the modeline to use, with the tag your `Gemfile` names: `trunk`'s schema describes what comes next, which your Fledge may refuse. A modeline that names `trunk` still works.

### Fixed

- On Windows, an app started through a symbolic link to its program, as winget links a portable package's program into its Links folder, runs; it had looked for its files beside the link and exited with 66, saying `fledge.cfg` was missing.
- On macOS, `fledge build` tries `hdiutil create` again, after 2, 4, 8, and 16 seconds, when it fails with "Resource busy" because another process holds its scratch volume, as happens now and then on GitHub's macOS runners; it had failed the build at once.
- On iOS, an app launched with `OS_ACTIVITY_DT_MODE` in its environment, whatever its value, as a developer tool may launch it, leaves its standard output and standard error to that tool instead of forwarding them to os_log, which copied each line back to standard error until the app froze. Without it, the lines go to os_log as before.
- On Windows, `fledge build` takes a gem whose compiled files link DLLs every Windows has in System32 for windows, input, graphics, and sound (`avrt`, `cfgmgr32`, `comctl32`, `d3d9`, `d3d11`, `dinput8`, `dsound`, `dwmapi`, `dxgi`, `hid`, `imm32`, `setupapi`), as a game library's precompiled Windows gem does; it had refused such a gem, saying the app could not load the DLL on another computer.
- On macOS and Linux, an app's `notices/NOTICES.txt` and SBOM, and `doc/licensing.md`, count `bin/ruby` among the files that hold Fledge's AGPL code, beside the launcher and the RubyGems defaults file; they had named only those two, though `bin/ruby` has carried Fledge's code since 0.3.0.

## [0.4.0] - 2026-11-04

### Added

- `fledge build ios` and `fledge build android` run a gem's `extconf.rb` with `CMAKE_TOOLCHAIN_FILE` naming a CMake toolchain file for each of the phone's targets, so a library the `extconf.rb` builds with CMake (3.21 or later) is built for each iOS slice and Android ABI and linked into the app; such a library had been built for the computer running the build.

### Changed

- When `Gemfile.lock` has an empty `CHECKSUMS` entry, which `bundle lock --add-checksums` leaves for a gem only `vendor/cache` holds, `fledge build` says after Bundler's message how to fill it: write the SHA-256 of each of the gem's `.gem` files into its entry.

### Fixed

- On macOS and Linux, the launcher and the runtime's `bin/ruby` keep an explicit `LC_ALL` or `LC_CTYPE`, `C` included, as `ruby` does; they had turned it into a UTF-8 locale. A C locale from `LANG`, or from no locale variable at all, still becomes UTF-8.
- `require "mkmf"` works in a built app on macOS, Linux, and Windows: runtimes now carry Ruby's C headers (`include/`), and the build-only companion no longer does. Runtimes grow by about 0.4 MB.
- On macOS and Linux, `binding.irb` opens IRB in an app with a Gemfile that does not lock irb, as under `bundle exec`; it had failed with Bundler's frozen-lockfile error naming `Gemfile.lock`.
- `fledge build` leaves every folder an earlier build went to out of the app, not only the current `--out`, so a build into `dist` and then one into `out` no longer ships the first build inside the second. The folder a build makes, or finds empty, gets a `CACHEDIR.TAG`, and any folder in the project that holds a valid one stays out of the app.
- On a phone, a C extension whose `extconf.rb` names the C++ runtime (`-lc++` or `-lstdc++`), as one over a C++ library does, links as a C++ one: with `-lc++` on iOS, and on Android with the NDK's C++ runtime linked in, instead of a `libc++_shared.so` the app does not carry.

## [0.3.0] - 2026-11-03

### Fixed

- On macOS and Linux, a runtime's `bin/ruby`, the Ruby `RbConfig.ruby` names, turns a bare C locale into a UTF-8 one as the launcher does, so a Ruby an app starts, a restart, or a gem's executable reads a folder whose name is not ASCII as UTF-8, and sets up the app's gems there; it had read such a folder as US-ASCII, and Bundler failed.
- On macOS and Linux, `exec RbConfig.ruby, $0, *ARGV`, and any other start of the app's own program through `RbConfig.ruby`, runs the app's launcher again, in the same process, so the restarted app has its gems set up and the person's `RUBYOPT`, `RUBYLIB`, and `GEM_HOME` hidden from its boot, and on macOS keeps its bundle; it had run as plain Ruby, which those settings could break. A script other than the app's program, or one after a Ruby option, still runs as plain Ruby. On Windows, start the app's `NAME.exe` again to restart it.
- In a macOS `.app`, `$0` and `__FILE__` name the app's program in `Contents/Resources/app`, the folder `__dir__` and Ruby's prefix name, so `File.dirname(__FILE__)` is `__dir__`; they had named it through the link in `Contents/MacOS`.
- On macOS, `fledge build` refuses a gem whose compiled file names a library the gem carries as `@rpath/NAME` or `@loader_path/NAME` that dyld would not find there, such as one reached only through a run path of `/opt/homebrew/lib`, naming the file and the run paths it searched; it had accepted any library of the same file name.
- `fledge build` says that a gem's server has no file for the gem, and to put it in `vendor/cache` or lock the gem to the source that has it, when the server answers 404 or 410, or when RubyGems.org answers 403 to a request without a login; it had told the developer to set a login.
- `fledge build` no longer copies RubyGems' "Successfully built RubyGem" report into its log for each gem whose executables it writes.

## [0.2.1] - 2026-11-03

### Fixed

- The first published release of the 0.2.0 changes: `v0.2.0`'s tag has no release, because a host of a runtime's pinned source was down. Downloads of pinned sources now fall back to hash-checked mirrors.

## [0.2.0] - 2026-11-03

### Added

- `fledge build ios` and `fledge build android` compile a gem's C and C++ extension (an `extconf.rb`) for the phone's targets and link it into the app, where `require` finds it by the name `create_makefile` gave. iOS needs Xcode; Android needs the NDK (`ANDROID_NDK_ROOT`, or the SDK's `ndk/` folder) on a Mac or Linux. The mobile runtimes gain `fledge_ruby_add_extension` for a host that registers its own extensions. A library the `extconf.rb` links, such as SDL3, links too: a static library with each iOS slice's own extensions, each framework whole, and a shared library from the extension's `-L` folders into the APK beside the extensions.
- A JSON Schema of `fledge.yml`, `lib/fledge/config.schema.json` in the gem, for editors that run Red Hat's YAML language server: put `# yaml-language-server: $schema=https://raw.githubusercontent.com/setdef/Fledge/trunk/lib/fledge/config.schema.json` on the file's first line to complete its keys and values and mark what `fledge build` would refuse.
- `programs` in `fledge.yml` lists several programs of one project, each with a `path` and its own `name`, `kind`, `identifier`, and `icon`; `fledge build` builds them all into one folder that shares one runtime, one copy of the project, and one set of gems. At most one is windowed, and the installers are its; on macOS the console programs live in its bundle's `Contents/MacOS`, linked from the folder. A path that names one of the programs builds it alone. A project without `programs` builds as before.
- `ios: { host: DIR }` and `android: { host: DIR }` in `fledge.yml` name a folder in the project whose files `fledge build ios` or `fledge build android` copies over the project it writes, before XcodeGen runs, so they survive every build: each replaces Fledge's file at its path, such as `Host/main.m` or `MainActivity.java`, or joins the project, and the build names the files it replaced on the error stream; the host folder itself is left out of the app's copy of the project. Fledge fills its `@@NAME@@` marks in a copy of its `project.yml`, Gradle files, manifest, `strings.xml`, or `MainActivity.java`. A host that is not a folder in the project fails the phone's build; desktop builds ignore both keys.

### Changed

- `fledge.cfg` gives each program of a multi-program app a section, `[NAME]`, which each copy of the launcher finds by its own file name; a copy renamed by hand exits with 66. Launchers from 0.1.0 and earlier refuse such a file.
- A phone's gem with an extension that no `extconf.rb` builds (Rake, CMake, Cargo) or that is Rust fails the build with a message naming the gem, as every extension did before.

## [0.1.0] - 2026-11-02

Versions now follow ordinary 0.MINOR.PATCH numbering; the `0.0.1.pre.N` form ended at 0.0.1.pre.17. Nothing else about how releases are made or fetched changed: a release is still a git tag and a GitHub Release with the runtimes, and `fledge build` downloads the runtimes for its own version.

### Added

- A windowed app on glibc Linux (`x86_64-linux`, `aarch64-linux`) can have a `.deb` installer, `NAME-PLATFORM.deb`, which `dpkg-deb` builds; ask for it with `installers: [appimage, deb]` in `fledge.yml` (it is not in the default list). `apt install ./NAME-PLATFORM.deb` installs the app in `/usr/lib/IDENTIFIER` with its desktop entry and icons where desktops look, needing glibc 2.39 or newer, and removing the package removes them. Without `dpkg-deb` the build fails, saying to install dpkg.

## [0.0.1.pre.17] - 2026-11-01

### Added

- Gem servers that need a login, or that Bundler mirrors, work as under Bundler: `fledge build` asks each server through the mirror (`bundle config mirror.URL`) and with the login (`bundle config HOST USER:PASSWORD`, or one in the Gemfile's source URL) Bundler's settings give it, and a server that refuses the login fails the build with the gem's name and how to set one.
- A gem from git with `submodules: true` ships with its submodules checked out.
- A gem from a folder outside the project (`path: "../shared"`) ships in `app/vendor/cache/NAME`, where Bundler looks for a copy of a path gem.
- A path gem with an extension, inside the project or outside, and a project that is a gem with an extension, is compiled for the runtime's Ruby, and its compiled files replace those compiled for the developer's own.
- The executables of the gems an app ships, other than the project's own, are written into the runtime's `bin/` (`ruby/bin` on Windows) as the runtime's own gems' are, and run with no Ruby on the person's computer; find one at `File.join(Gem.bindir, NAME)` (`NAME.bat` on Windows).

### Changed

- The groups an app ships follow Bundler's `with` and `without` settings: a group declared `optional: true` ships only when the project's settings (`BUNDLE_WITH`) name it, and the app's `.bundle/config` carries both settings, so its Bundler sets up the groups that shipped.

### Fixed

- A build no longer fails when an app locks a gem with a RubyGems plugin that the runtime has a loader for, such as the `rdoc` that `irb` asks for: the runtime's loader stays.

## [0.0.1.pre.16] - 2026-11-01

### Added

- Windows on ARM64, `aarch64-mingw-ucrt`: `fledge build` on Windows 11 on ARM64 builds an app that runs there natively, from a runtime of RubyInstaller 4.0.9-1's ARM64 build, with every Windows feature: the GUI launcher, version information and icon, the NSIS installer, and `--sign`. Its tools (rcedit, NSIS, `llvm-readobj`) run under Windows' x64 emulation. A gem must publish an `aarch64-mingw-ucrt` build or compile there; sqlite3 2.10.2 does neither.

## [0.0.1.pre.15] - 2026-11-01

### Added

- musl Linux targets, `x86_64-linux-musl` and `aarch64-linux-musl`, for Alpine and other distributions built on musl: `fledge build` on such a computer builds an app (and, for a windowed one, its desktop entry and AppImage) that runs there with no Ruby, from a runtime Fledge's CI builds from Ruby 4.0.9's source in Alpine, with OpenSSL 3.6.5, libyaml 0.2.5, libffi 3.5.2, and zlib 1.3.2 compiled into its extensions, YJIT, and musl's own `crypt`. A compiled gem may need only musl's C library and zlib, as PEP 656's musllinux wheels may.

## [0.0.1.pre.14] - 2026-11-01

### Added

- `fledge build --sign IDENTITY` signs a desktop app with your own identity, after Fledge has written everything into it and before it archives it: on macOS, with a code signing identity from your keychain (or `-` for ad hoc), every Mach-O program and library, the bundle, and the disk image, by `codesign`, with the hardened runtime, a secure timestamp, and the entitlements `com.apple.security.cs.allow-unsigned-executable-memory` (for YJIT) and `com.apple.security.cs.disable-library-validation`; on Windows, with the SHA-1 thumbprint of a code signing certificate in your store, every `.exe`, `.dll`, and `.so`, and the NSIS setup program and its uninstaller, by the Windows SDK's `signtool`, with SHA-256 and a timestamp from DigiCert's server. Linux and phone builds refuse it. Unsigned builds are the default, as before. Fledge does not notarize.

## [0.0.1.pre.13] - 2026-11-01

Nothing an app's developer or its users can observe changed: this release proves, on every platform, that Ctrl-C and a closed terminal end a built console app as they end `ruby main.rb`, and that a Windows console's code page reaches it as it reaches `ruby.exe`.

## [0.0.1.pre.12] - 2026-11-01

### Changed

- `fledge build` checks every runtime and build-only companion it downloads, and every one it finds in its cache, against the SHA-256 its own gem pins in `lib/fledge/SHA256SUMS`, never against what the release says, so a release asset replaced after its version was tagged fails the build. A cached runtime that does not match is downloaded again. A Fledge between releases, which pins no runtimes of its own version, says to install a release or set `FLEDGE_RUNTIME_DIR`.
- Each release's `SHA256SUMS` is the gem's `lib/fledge/SHA256SUMS`, byte for byte.

## [0.0.1.pre.11] - 2026-11-01

### Changed

- `fledge build` reads the compiled files of an app's gems with the system's own tools rather than its own readers of ELF, Mach-O, and PE: on macOS, Xcode's command line tools' `objdump`, and on Linux binutils' `objdump`, each needed only when the app's gems carry compiled files; on Windows, LLVM 23.1.4's `llvm-readobj`, which the Windows runtime carries in `tools/` (ADR 013).
- `fledge build` judges only the compiled files of its own system's format (ELF on Linux, Mach-O on macOS, PE on Windows) for the libraries they need; a gem that carries another system's files no longer fails the build for them.

## [0.0.1.pre.10] - 2026-11-01

### Added

- `fledge build ios` writes an Xcode project for an app on iPhone and iPad (iOS 15 and later, arm64), on a Mac with Xcode and XcodeGen, and `fledge build android` a Gradle project for Android (API 26 and later, targeting API 36, native libraries aligned for 16 KB pages), with Gradle 9.8.2's wrapper, on a Mac, x86-64 Linux, or Windows: `DIR/NAME-ios/` and `DIR/NAME-android/`, around the release's mobile runtime, with the app's project, its gems, the runtime's notices, and a small host app that runs the app's program and sends its output to os_log or logcat. Neither signs anything; you sign and submit the app.
- A phone's app takes `fledge.yml`'s `identifier` (required) as its bundle identifier or `applicationId`, its `name`, its `version` (Android's `versionCode` from its first three numbers), and its icon: `ICON-1024.png` for iOS, and `ICON-48.png`, `-72`, `-96`, `-144`, and `-192` for Android.
- A phone's app ships each gem's `ruby` build, set up by Bundler with `force_ruby_platform`, so its `Gemfile.lock` must lock `ruby`; a gem with an extension to compile fails the build.
- An iOS project's privacy manifest names the required-reason APIs Ruby calls: file timestamps (C617.1) and system boot time (35F9.1).
- The mobile runtimes' embedding API gains `fledge_ruby_run_app`, and on Android `FledgeRuby.runApp` and `startApp`, which run the app `fledge.cfg` names, with Bundler set up for its Gemfile, as the desktop launcher does.

### Fixed

- On iOS, a line of an app's output too long for one os_log entry no longer loses a space where it is split: the entries are cut before whitespace, which the unified log trims from an entry's end.

## [0.0.1.pre.9] - 2026-10-28

### Added

- Mobile runtimes, as release assets beside the desktop ones, with their SBOMs and NOTICES: `fledge-runtime-VERSION-ios.tar.gz`, holding `FledgeRuby.xcframework` for iOS and iPadOS devices and the Simulator (`arm64-ios`, `arm64-ios-simulator`), and `fledge-runtime-VERSION-android.tar.gz`, holding `FledgeRuby.aar` for Android's arm64-v8a and x86_64 (`aarch64-linux-android`, `x86_64-linux-android`). Each is CRuby 4.0.9 built from source as an interpreter, with its extensions linked in, OpenSSL 3.6.5, libyaml 0.2.5, on Android libffi 3.5.2, every default and bundled gem as a gem (fiddle left out on iOS), Mozilla's CA certificates, and a UTF-8 locale, started by a small embedding API (`fledge_ruby_run`, `fledge_ruby_forward_output`, and on Android `org.setdef.fledge.FledgeRuby`) that sends standard output and standard error to os_log or logcat. `fledge build` does not build mobile apps yet.

## [0.0.1.pre.8] - 2026-10-28

### Changed

- **Breaking:** `fledge.yml`'s `icon` names the icon's files without an extension, as Briefcase's does (`icon: icons/app`), and each platform takes its own, as you make it: `icons/app.icns` on macOS, `icons/app.ico` on Windows, and `icons/app-16.png`, `-32`, `-64`, `-128`, `-256`, and `-512` on Linux. Fledge no longer makes them from one PNG; an `icon` that ends in `.png` fails, saying what to write.
- **Breaking:** on a computer with no FUSE, an AppImage says so and runs only when asked to extract itself (`APPIMAGE_EXTRACT_AND_RUN=1` or `--appimage-extract-and-run`), as every AppImage does; it no longer extracts itself unasked.
- A built app's archive is written, and a runtime unpacked, by the computer's own tar: GNU tar on Linux, bsdtar on macOS, and `System32\tar.exe` on Windows 10 and 11, which writes the `.zip`.
- On macOS, a windowed app's `Info.plist` is written by `plutil`, the bundle is signed ad hoc by `codesign`, and its disk image is made by `hdiutil`, all of which come with macOS. The disk image is a Mac OS Extended volume, as create-dmg makes, rather than the case-sensitive one Fledge wrote.
- On Windows, a program's version information and icon are written by rcedit 2.0.0 (MIT), which Windows runtimes carry in `tools/rcedit.exe` and no app holds; the runtime's folder of build tools, `installer/`, is now `tools/`. Linux apps' hicolor icons are the six sizes Briefcase asks for, no longer eight.
- A Linux app's AppImage begins with AppImage's own type 2 runtime, release 20251108, as AppImage publishes it (MIT, with libfuse 3.15.0, LGPL-2.1, squashfuse, zstd, zlib, mimalloc, and musl linked in), and its file system is written by `mksquashfs` with appimagetool's options, so building one needs squashfs-tools 4.4 or newer (`apt install squashfs-tools`). Each Linux release's source bundle now holds the runtime's source and libfuse's, and every Linux app's notices name them.
- A Windows app's NSIS installer is compressed with LZMA, NSIS's default, in place of zlib, and compiled by NSIS 3.13's own `makensis.exe`, which the Windows runtime now carries in `tools/nsis` with the stub, plug-ins, and Modern UI. NSIS's LZMA module is under the Common Public License 1.0; each Windows release's source bundle now holds NSIS's source, and every Windows app's notices say where it is.

### Removed

- **Breaking:** `fledge build` builds only for the computer it runs on; `-t` and `--target` are gone, and say so. Build the macOS app on a Mac, the Windows app on Windows, and each Linux app on Linux, as Tauri and Briefcase do.
- The `fledge-makensis-VERSION-PLATFORM.tar.gz` release assets, and the download of makensis: a Windows installer is built on Windows with the runtime's NSIS.

## [0.0.1.pre.7] - 2026-10-28

### Added

- Installers for windowed apps, each built beside its archive from any computer: `NAME-arm64-darwin.dmg`, a disk image of the app's bundle with a link to Applications, which hdiutil verifies and whose bundle stays signed; `NAME-x64-mingw-ucrt-setup.exe`, an NSIS installer that installs for the person who runs it, with no administrator, into `%LOCALAPPDATA%\Programs\NAME`, makes a Start menu shortcut carrying the app's identifier as its AppUserModelID (so Windows shows the app's notifications), offers an unchecked desktop shortcut, registers an uninstaller, and installs silently with `/S`; and `NAME-PLATFORM.AppImage` for Linux, which runs from its own FUSE mount, or extracts itself and runs where there is no FUSE.
- `fledge.yml` takes `installers`, a list of `dmg`, `nsis`, and `appimage`, or `[]`; a windowed app gets all three by default, and a console app none.
- `fledge build` prints each installer's path after its archive's.
- Linux runtimes carry `installer/appimage-runtime`, Fledge's build of AppImage's type 2 runtime (MIT), with squashfuse (BSD-2-Clause) and zlib compiled in and no libfuse, which it loads from the computer; the Windows runtime carries `installer/nsis/`, NSIS 3.13's stubs, plug-ins, and Modern UI (zlib license). No app's folder or archive holds either.
- Each release carries `fledge-makensis-VERSION-PLATFORM.tar.gz`, NSIS 3.13's makensis for each computer that builds apps, which `fledge build` downloads for an NSIS installer.

## [0.0.1.pre.6] - 2026-10-28

### Added

- Windowed apps: `kind: windowed` in `fledge.yml` builds an `.app` bundle for macOS, signed ad hoc so it runs on Apple Silicon and passes `codesign --verify --strict --deep`; a program Windows starts without a console, from the new `launcherw.exe` every Windows runtime carries; and, for Linux, the folder with `IDENTIFIER.desktop` and the icon in `share/icons/hicolor/`. Each builds from any computer.
- `fledge.yml` takes `kind`, `identifier`, `version`, `icon`, `publisher`, and `copyright`. A windowed app needs an `identifier`; `version` defaults to the gemspec's (or `0.0.0`), and `publisher` to its authors.
- Every Windows app's program carries version information (FileDescription, which Task Manager shows, ProductName, CompanyName, LegalCopyright, and the versions) and, with an `icon`, the app's icon.
- `icon` is one square PNG of at least 1024x1024 pixels, which Fledge makes into an `.icns` for macOS, icon resources for Windows, and hicolor PNGs for Linux.
- On Windows, an app with an `identifier` takes it as its AppUserModelID when it starts.

## [0.0.1.pre.5] - 2026-10-28

### Removed

- `fledge build` no longer judges an app's gems by their licenses, which are the app developer's to decide: a GPL, AGPL, MPL, or LGPL gem, a gem whose license is unknown, and one that declares none all ship, and an LGPL gem no longer needs its source pinned.
- A native gem's compiled files may hold any library: nokogiri's precompiled builds for `arm64-darwin` and `x64-mingw-ucrt`, and its build from source on Windows, which link GNU libiconv in, now ship. Compiled code no longer needs a review in Fledge's map or a `compiled` entry in `fledge.yml`, and a Rust extension's crates are no longer read with `cargo metadata` or judged.
- `notices/GEMS.txt`, and the warning for a gem that ships no license file. Each gem ships with its own files, its license files among them, in its own folder; `notices/` holds the notices of what Fledge itself puts in an app.
- **Breaking:** `fledge.yml`'s `licenses` and `compiled` keys. A `fledge.yml` that still has either fails the build, as any key Fledge does not know does; `name` is the one key left.

## [0.0.1.pre.4] - 2026-10-27

### Added

- `fledge build` compiles a gem with an extension to compile (one published only as source, such as redcarpet, or one from git) when the target is the platform it runs on, against the runtime's own Ruby: Xcode's command line tools on macOS (for macOS 14 and later), the C compiler on Linux, RubyInstaller's MSYS2 UCRT64 tools on Windows, and cargo for a Rust extension. `bundle config build.NAME` options reach the gem's `extconf.rb`, and `notices/GEMS.txt` says each gem was compiled, with which options.
- For any other target, such a gem fails the build, naming it and saying to build on that platform or choose a precompiled version.
- nokogiri ships for `arm64-darwin` when built from source on a Mac (`force_ruby_platform: true`, with `bundle config build.nokogiri --disable-xml2-legacy`), using macOS's own iconv.
- Git gems ship, from any computer, at the commit the lockfile locks, fetched into `~/.cache/fledge/git`: each gem's own folder of the checkout, where Bundler keeps it, with its gemspec evaluated, and none of the rest of its repository; a git gem's extension compiles as above.
- A Rust extension's crates, read from its build's `Cargo.lock` with `cargo metadata`, are listed in `notices/GEMS.txt` (those compiled in, and those that ran only while it compiled), and each must be under a license that asks nothing beyond notices.
- Each release carries `fledge-runtime-VERSION-PLATFORM-dev.tar.gz`, the runtime's build-only companion of Ruby's headers and libraries, which `fledge build` downloads only to compile a gem, and never ships.
- An LGPL gem ships, as its own files that whoever receives the app may replace, when its exact source is pinned: the gem itself when it is built for every platform or from git, and for a precompiled build its source package of the same version, which the lockfile must lock (`bundle lock --add-platform ruby`); `notices/GEMS.txt` names the source and what the LGPL asks. ratatui_ruby 1.5.2 ships this way.
- ratatui_ruby's precompiled builds are reviewed: each one's Rust crates, for its operating system, are listed in `notices/GEMS.txt`.
- `Unicode-3.0`, `Unicode-DFS-2016`, and `WTFPL` are notice-only licenses.
- `notices/GEMS.txt` quotes the license texts in a gem's `LICENSES/` folder.

### Changed

- A gem's compiled file that needs a shared library neither its operating system (on Linux, what manylinux_2_39 allows), the runtime, nor the gem itself provides fails the build.
- A path gem inside the project whose gemspec has an extension fails the build, since Bundler never compiles one.
- Which lockfile platforms, and which builds of a gem, fit a target is judged as the built app's Bundler judges it, from the runtime's own platform (`arm64-darwin-23` on macOS): a lockfile platform or gem built for `arm64-darwin-23` now fits `arm64-darwin`, and one built for `arm64-darwin-24` does not.

## [0.0.1.pre.3] - 2026-10-27

### Added

- `fledge build` reads every compiled file of every native gem an app ships, and fails, naming the gem, the files, the library, and its license, when one has an LGPL or GPL library compiled in; nokogiri's builds for `arm64-darwin` and `x64-mingw-ucrt` compile in GNU libiconv, so they are refused, and its Linux builds ship.
- Compiled code in a gem Fledge has not reviewed fails the build until `fledge.yml` says what it holds, under `compiled`; sqlite3, nokogiri, ffi, pg, google-protobuf, and prism are reviewed.
- An LGPL library a gem ships as its own shared library, which another of its files loads, ships when `fledge.yml` names its file (`shared_library`) and where its source is (`source`).
- `notices/GEMS.txt` lists, under each gem, the libraries its compiled files hold, their licenses, and their files.
- `blessing` (SQLite), `PostgreSQL`, and `LicenseRef-krb5` (MIT Kerberos's NOTICE) are notice-only licenses.

### Changed

- In an app with a Gemfile, `ENV` is what `bundle exec` gives: Bundler's settings over the person's own, so `RUBYOPT` is `-r.../bundler/setup` followed by the person's `RUBYOPT`, and `BUNDLER_ORIG_*` records the person's values; `Bundler.original_env`, `with_original_env`, `unbundled_env`, and `with_unbundled_env` give the person's environment, with their `RUBYOPT`, `GEM_HOME`, and the rest. They gave an environment without the person's Ruby settings.

## [0.0.1.pre.2] - 2026-10-27

### Added

- `fledge build PATH` builds the program you already run: a file such as `exe/my_cool_app`, `bin/server`, or `main.rb`, or a folder, which means its gemspec's one executable or its `main.rb`. Its project, the nearest folder up with a `Gemfile`, `gems.rb`, gemspec, or `fledge.yml`, ships as `app/`, without `.git`, `.bundle`, `vendor/bundle`, `vendor/cache`, or the output folder.
- An app with a Gemfile ships the gems its `Gemfile.lock` locks for each target, without the `development` and `test` groups, installed beside Ruby's own gems, and runs with Bundler set up as `bundle exec` would, with Warbler's settings for a packed app (frozen, system gems, no auto-install, no version switch) in `app/.bundle/config`. The project's gemspecs ship evaluated.
- Gems download from the lockfile's gem server into `~/.cache/fledge/gems` (or `$XDG_CACHE_HOME/fledge/gems`), checked against the lockfile's `CHECKSUMS`; `vendor/cache` and RubyGems' own caches are looked in first.
- `fledge build` refuses, naming each gem and what to do: a target the lockfile does not lock, a gem without a checksum, a gem from git or from a folder outside the project, a gem with an extension that would have to be compiled, a gem that does not support Ruby 4.0.9, a Gemfile `ruby` other than 4.0.9, a lockfile the Gemfile has moved past, and a gem whose license asks more than keeping its notices (or declares none).
- An optional `fledge.yml` at the project's root: `name`, the app's name, and `licenses`, a gem's license where its gemspec declares none or the wrong one.
- `notices/GEMS.txt` in an app with gems: each gem, its license, where it came from, and the text of its license files; `fledge build` warns when a gem ships none.
- A built app's `fledge.cfg`, beside its program, names the program and Gemfile it runs; the program exits 66 when either it or its program is missing, and 70 when it is damaged or Bundler cannot set up the gems.

### Changed

- NAME, the built folder's and the program's name, is the gemspec's name, or else the project folder's, camelized (`my_cool_app` is `MyCoolApp`, `hello` is `Hello`), unless `fledge.yml` names it; it was the app folder's name as it was.
- A build failure may print several `fledge build:` lines, one for each problem.

## [0.0.1.pre.1] - 2026-10-27

### Added

- `fledge --help` (`-h`, `-?`) and `fledge --version` (`-v`), on standard output with exit status 0. A bare `fledge` and every usage error print a short usage and `Try 'fledge --help'.` on standard error and exit 2; a failed build exits 1.
- `fledge build [-t PLATFORM]... [-o DIR] [PATH]`: copies the app in PATH into a runtime for each target and writes `DIR/NAME-PLATFORM/` and `DIR/NAME-PLATFORM.tar.gz` (`.zip` for Windows), printing each archive's path. Targets: `arm64-darwin`, `x86_64-linux`, `aarch64-linux`, `x64-mingw-ucrt`.
- Windows (`x64-mingw-ucrt`) apps: `NAME.exe` beside RubyInstaller 4.0.9-1's Ruby in `ruby\`, in a `.zip`, built from any platform.
- Runtimes download from the GitHub Release of Fledge's version into `~/.cache/fledge/runtimes` (or `$XDG_CACHE_HOME/fledge/runtimes`), checked against the release's `SHA256SUMS`; `FLEDGE_RUNTIME_DIR` names a folder of runtimes to use instead.
- Runtimes carry Ruby 4.0.9 from rv-ruby release `20261023` with its standard library, default gems, and bundled gems (not rv-ruby's extra bootsnap and msgpack), Ruby's own `bin/ruby` and the gems' executables, libxcrypt 4.5.2 as a shared library on Linux, libffi 3.5.2 in fiddle on Linux, and, in `notices/`, `NOTICES.txt` (every component, its license, how it ships, its source, and every license text) and `sbom.spdx.json` (an SPDX 2.3 SBOM), both from the license audit every runtime passes before it is archived. Linux apps need glibc 2.39 or newer.
- The Windows runtime carries Ruby 4.0.9 from RubyInstaller 4.0.9-1 (checked against its PGP signature) with its standard library, default gems, bundled gems, `ruby.exe`, `rubyw.exe`, the gems' wrappers, and DLLs (OpenSSL 3.6.5, libyaml 0.2.5, zlib 1.3.2, GMP 6.3.0, libffi, winpthreads), and Fledge's RubyGems defaults in place of RubyInstaller's.
- A built app runs `app/main.rb` as `ruby main.rb` would: no `-I` for the app's folder (load its files with `require_relative`) and no `--yjit`. The person's `RUBY*`, `GEM_*`, `GEMRC`, `BUNDLE_*`, and `BUNDLER_*` variables are hidden from Ruby's boot and the app's gems are the runtime's, but they are back in `ENV` before `main.rb` runs, so child processes see them.
- A built app's program exits 66 when its `app/main.rb` is missing and 70 when the rest of the runtime is broken, with `NAME: message` on standard error.
- Runtimes leave out nkf's JRuby-only Java sources (`ext/java`), from the gem's folder and from its cached `nkf-0.2.0.gem`.
- Each release attaches, per platform, the runtime, its SBOM (`.spdx.json`) and NOTICES (`-NOTICES.txt`), and for Linux and Windows the source of their LGPL libraries, libxcrypt and GNU MP (`-lgpl-sources.tar.gz`), with `SHA256SUMS` over all of them.
- `doc/licensing.md`: what ships in an app on each platform, under which license, and what each license asks of app developers.

[Unreleased]: https://github.com/setdef/Fledge/compare/v0.37.13...HEAD
[0.37.13]: https://github.com/setdef/Fledge/releases/tag/v0.37.13
[0.37.12]: https://github.com/setdef/Fledge/releases/tag/v0.37.12
[0.37.11]: https://github.com/setdef/Fledge/releases/tag/v0.37.11
[0.37.10]: https://github.com/setdef/Fledge/releases/tag/v0.37.10
[0.37.9]: https://github.com/setdef/Fledge/releases/tag/v0.37.9
[0.37.8]: https://github.com/setdef/Fledge/releases/tag/v0.37.8
[0.37.7]: https://github.com/setdef/Fledge/releases/tag/v0.37.7
[0.37.6]: https://github.com/setdef/Fledge/releases/tag/v0.37.6
[0.37.5]: https://github.com/setdef/Fledge/releases/tag/v0.37.5
[0.37.4]: https://github.com/setdef/Fledge/releases/tag/v0.37.4
[0.37.3]: https://github.com/setdef/Fledge/releases/tag/v0.37.3
[0.37.2]: https://github.com/setdef/Fledge/releases/tag/v0.37.2
[0.37.1]: https://github.com/setdef/Fledge/releases/tag/v0.37.1
[0.37.0]: https://github.com/setdef/Fledge/releases/tag/v0.37.0
[0.36.0]: https://github.com/setdef/Fledge/releases/tag/v0.36.0
[0.35.0]: https://github.com/setdef/Fledge/releases/tag/v0.35.0
[0.34.0]: https://github.com/setdef/Fledge/releases/tag/v0.34.0
[0.33.0]: https://github.com/setdef/Fledge/releases/tag/v0.33.0
[0.32.0]: https://github.com/setdef/Fledge/releases/tag/v0.32.0
[0.31.0]: https://github.com/setdef/Fledge/releases/tag/v0.31.0
[0.30.3]: https://github.com/setdef/Fledge/releases/tag/v0.30.3
[0.30.2]: https://github.com/setdef/Fledge/releases/tag/v0.30.2
[0.30.1]: https://github.com/setdef/Fledge/releases/tag/v0.30.1
[0.30.0]: https://github.com/setdef/Fledge/releases/tag/v0.30.0
[0.29.0]: https://github.com/setdef/Fledge/releases/tag/v0.29.0
[0.28.0]: https://github.com/setdef/Fledge/releases/tag/v0.28.0
[0.27.0]: https://github.com/setdef/Fledge/releases/tag/v0.27.0
[0.26.0]: https://github.com/setdef/Fledge/releases/tag/v0.26.0
[0.25.0]: https://github.com/setdef/Fledge/releases/tag/v0.25.0
[0.24.0]: https://github.com/setdef/Fledge/releases/tag/v0.24.0
[0.23.0]: https://github.com/setdef/Fledge/releases/tag/v0.23.0
[0.22.0]: https://github.com/setdef/Fledge/releases/tag/v0.22.0
[0.21.0]: https://github.com/setdef/Fledge/releases/tag/v0.21.0
[0.20.0]: https://github.com/setdef/Fledge/releases/tag/v0.20.0
[0.19.2]: https://github.com/setdef/Fledge/releases/tag/v0.19.2
[0.19.1]: https://github.com/setdef/Fledge/releases/tag/v0.19.1
[0.19.0]: https://github.com/setdef/Fledge/releases/tag/v0.19.0
[0.18.0]: https://github.com/setdef/Fledge/releases/tag/v0.18.0
[0.17.0]: https://github.com/setdef/Fledge/releases/tag/v0.17.0
[0.16.0]: https://github.com/setdef/Fledge/releases/tag/v0.16.0
[0.15.0]: https://github.com/setdef/Fledge/releases/tag/v0.15.0
[0.14.0]: https://github.com/setdef/Fledge/releases/tag/v0.14.0
[0.13.0]: https://github.com/setdef/Fledge/releases/tag/v0.13.0
[0.12.0]: https://github.com/setdef/Fledge/releases/tag/v0.12.0
[0.11.0]: https://github.com/setdef/Fledge/releases/tag/v0.11.0
[0.10.0]: https://github.com/setdef/Fledge/releases/tag/v0.10.0
[0.9.0]: https://github.com/setdef/Fledge/releases/tag/v0.9.0
[0.8.0]: https://github.com/setdef/Fledge/releases/tag/v0.8.0
[0.7.0]: https://github.com/setdef/Fledge/releases/tag/v0.7.0
[0.6.0]: https://github.com/setdef/Fledge/releases/tag/v0.6.0
[0.5.1]: https://github.com/setdef/Fledge/releases/tag/v0.5.1
[0.5.0]: https://github.com/setdef/Fledge/releases/tag/v0.5.0
[0.4.0]: https://github.com/setdef/Fledge/releases/tag/v0.4.0
[0.3.0]: https://github.com/setdef/Fledge/releases/tag/v0.3.0
[0.2.1]: https://github.com/setdef/Fledge/releases/tag/v0.2.1
[0.2.0]: https://github.com/setdef/Fledge/releases/tag/v0.2.0
[0.1.0]: https://github.com/setdef/Fledge/releases/tag/v0.1.0
[0.0.1.pre.17]: https://github.com/setdef/Fledge/releases/tag/v0.0.1.pre.17
[0.0.1.pre.16]: https://github.com/setdef/Fledge/releases/tag/v0.0.1.pre.16
[0.0.1.pre.15]: https://github.com/setdef/Fledge/releases/tag/v0.0.1.pre.15
[0.0.1.pre.14]: https://github.com/setdef/Fledge/releases/tag/v0.0.1.pre.14
[0.0.1.pre.13]: https://github.com/setdef/Fledge/releases/tag/v0.0.1.pre.13
[0.0.1.pre.12]: https://github.com/setdef/Fledge/releases/tag/v0.0.1.pre.12
[0.0.1.pre.11]: https://github.com/setdef/Fledge/releases/tag/v0.0.1.pre.11
[0.0.1.pre.10]: https://github.com/setdef/Fledge/releases/tag/v0.0.1.pre.10
[0.0.1.pre.9]: https://github.com/setdef/Fledge/releases/tag/v0.0.1.pre.9
[0.0.1.pre.8]: https://github.com/setdef/Fledge/releases/tag/v0.0.1.pre.8
[0.0.1.pre.7]: https://github.com/setdef/Fledge/releases/tag/v0.0.1.pre.7
[0.0.1.pre.6]: https://github.com/setdef/Fledge/releases/tag/v0.0.1.pre.6
[0.0.1.pre.5]: https://github.com/setdef/Fledge/releases/tag/v0.0.1.pre.5
[0.0.1.pre.4]: https://github.com/setdef/Fledge/releases/tag/v0.0.1.pre.4
[0.0.1.pre.3]: https://github.com/setdef/Fledge/releases/tag/v0.0.1.pre.3
[0.0.1.pre.2]: https://github.com/setdef/Fledge/releases/tag/v0.0.1.pre.2
[0.0.1.pre.1]: https://github.com/setdef/Fledge/releases/tag/v0.0.1.pre.1
