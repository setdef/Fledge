# How-to guides

Each guide gets one task done. They assume you have built an app once, as [the tutorial](../tutorial.md) does, and link to [the reference](../reference/README.md) for every option they don't use.

## Install

- [Install Fledge](install-fledge.md): install `fledge` as a gem, with Homebrew, Scoop, or mise, or from its archive, and later upgrade it, remove it, or change how you installed it.

## Present the app

- [Make a windowed app](windowed-app.md): make an app that opens windows, with an identifier, an icon, and installers for each desktop.
- [Open files and folders](file-associations.md): let people open your app's documents from their file manager, and read their paths in `ARGV`.
- [Ship several programs in one app](several-programs.md): put a windowed app and its command line, or a game and its server, in one folder.
- [Record sound in a Mac app](microphone.md): ask macOS for the microphone, with an entitlement and a key of `Info.plist`.

## Gems

- [Ship gems with C extensions](native-gems.md): compile gems, keep a Linux app running on old distributions, and carry the libraries a gem needs from each system.
- [Compile a Mac or iOS app's gems once](compile-once-on-a-mac.md): compile them on a Mac, or a CI service's, and then build the app on Linux or Windows.
- [Ship gems from private servers, git, and folders](gem-sources.md): logins, `vendor/cache`, checksums, and which gem groups ship.
- [Make your app smaller](smaller-apps.md): keep files and gems out of the app.
- [Write a gem that apps can ship](write-a-gem.md): for a gem's author. Try the gem in an app, compile it for other platforms and phones, and use another gem's libraries.

## Ship

- [Build your app for every platform](every-platform.md): choose the computers to build on, build for macOS, Linux, and Windows from one of them, and build on a CI service.
- [Include the notices of your app's gems](gem-notices.md): find the licenses of the gems, and of what they compile in, and put the missing notices in the app.
- [Publish your app to package registries](packages.md): write your app as a gem, npm packages, or a wheel, try it, and publish it to RubyGems.org, npm, or PyPI.
- [Publish your app through Homebrew, Scoop, WinGet, or mise](package-managers.md): put your app's archives in a release, and write the file or the line with which each package manager installs them.
- [Let people install your app with one line](install-scripts.md): write scripts that install the app from its GitHub releases, and put a line for each system on your website.
- [Sign and notarize an app](signing.md): sign with a Developer ID or a Windows certificate, have Apple notarize, or sign with your own command.
- [Build for iPhone and Android](phones.md): write an Xcode or Gradle project, run a program on the Simulator or an emulator, and change the native host.
- [Install a console app by hand](install-a-console-app.md): unpack an app's archive and put its program on `PATH`, on macOS, Linux, and Windows, or install its `.deb` or `.rpm`.
- [Build without reaching GitHub](runtimes.md): fill the runtime cache ahead of time, keep runtimes in a folder, or mirror Fledge's release.

## Build apps for other people

- [Build an app from another app](build-from-an-app.md): put Fledge in an app, such as a game engine, that runs and builds what people make with it, on a computer with no Ruby.
- [Build apps from your own tool](build-apps-from-your-own-tool.md): have a tool that developers install as a gem download a release's `fledge`, check it, and run it.
