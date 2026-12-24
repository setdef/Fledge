# Phone runtimes

A phone runs no program of Fledge's, so a phone's runtime is Ruby as a library: an XCFramework for iOS, with a slice for devices and one for the Simulator, and an AAR for Android, with a library for each ABI. Each is the ruby that Outfit builds (ADR 110), as its release publishes it, with Fledge's C beside it, an embedding API of three functions that a host program calls: as source on iOS, and built into a library on Android. [Phone projects](phone-projects.md) places these runtimes in a project; this document maps what they are.

## The pieces

| Piece | Where | Role |
| - | - | - |
| the embedding API | `runtime/mobile/fledge_ruby.h`, `fledge_ruby.c` | starts Ruby on an app's program or a script, and forwards output; `FledgeRuby/` in the iOS runtime, which an app's Xcode project compiles into `FledgeRuby.framework`, linked against Outfit's `OutfittedRuby.framework`, and `libfledgeruby.so` on Android, linked against Outfit's `libruby.so` |
| output forwarding | `output.c`, `apple.c`, `android.c` | sends standard output and error, line by line, to the system log, and to a console when there is one |
| Android's file layout | `library_links.c`, `commands.c`, `ruby_program.c` | links Ruby's tree to the native libraries Android installed, places each ABI's files, and runs gems' commands through Fledge's ruby program, in place of Outfit's `librubyexe.so`, which doesn't start an app's program through Fledge's start or read gems' commands |
| Android's Java | `runtime/mobile/android/.../FledgeRuby.java` | unpacks the app's archive from the APK's assets, sets `HOME`, and starts Ruby on the main thread or a thread of its own |
| iOS's build | `tasks/runtime_builder/ios.rb` | unpacks Outfit's ruby (`OutfitArchive`), copies Fledge's C into `FledgeRuby/`, and compiles it against each slice with warnings as errors and clang's analyzer, keeping nothing compiled |
| Android's build | `tasks/runtime_builder/android.rb` | unpacks Outfit's ruby (`OutfitArchive`) and links Fledge's library and ruby program against its `libruby.so`, with the NDK, and packs them with the Java class as `FledgeRuby.aar` |
| the pins | `runtime/sources.yml`, `outfit` and `mobile` | each phone's ruby, in `outfit`; and in `mobile`, Xcode, the NDK, Gradle, the Android Gradle plugin, XcodeGen, and bundletool |

## The embedding API

A host calls three functions, declared in `fledge_ruby.h`:

- `fledge_ruby_forward_output(tag)` before anything prints, so the program's output reaches the log under the app's identifier;
- `fledge_ruby_run_app(root, argc, argv)` to run the program in `root`'s `fledge.cfg`, with Bundler set up as the desktop launcher sets it up, returning its status, or 66 or 70 as [the launcher](launcher.md) does; and
- `fledge_ruby_run(root, script, argc, argv)` to run another script as plain Ruby.

The templates' hosts call `fledge_ruby_run_app` on the main thread: iOS's `main` calls it directly, so the program's Ruby is what calls `UIApplicationMain`, and Android's `MainActivity` calls `FledgeRuby.startAppOnMainThread`, which unpacks the app on a thread of its own and then runs Ruby on the main thread. iOS links the app with a 64 MB main-thread stack, so Ruby has the stack it has on a desktop.

## Why Ruby is a shared library, with each extension a file

On a desktop, Ruby's own extensions, and default gems such as `openssl` and `psych`, are files that `require` finds by path, and the gems' specifications list them. A phone's runtime keeps that shape wherever its system allows, so that the program, and the gems' own code, see what they would see on a desktop:

- **iOS:** Ruby is Outfit's `OutfittedRuby.framework`, and each of Ruby's own extensions is a framework of its own, named for its feature, which the app embeds. Outfit's `outfit.links` lists, per slice, the path in Ruby's tree each framework answers to, and the project's build phase makes each framework and writes a link at that path, so `require` and `$LOADED_FEATURES` see the desktop's paths. A gem's extension, whether an `extconf.rb`, a Rakefile, or Cargo builds it, is a framework too, with a link at its path, and a static library its `extconf.rb` links from outside its gem is a framework of its own (see [Phone projects](phone-projects.md)).
- **Android:** Ruby is Outfit's `libruby.so`, and each extension a native library Android installs with the app. At start, `fledge_link_libraries` makes a link at each path `fledge.links` lists to the library Android extracted, so the tree looks as it does on a desktop, and `fledge_place_abi_files` moves the files that differ by ABI into place. The project writes `fledge.links` from the `outfit.links` of Outfit's release, and adds its own lines.

So the parity check finds only the differences a phone forces.

## A console

Output goes to the system log line by line, split between characters into entries of at most 1,000 bytes, with NUL bytes in a form each log keeps. Each stream keeps a copy of the original descriptor too, so a line also reaches a console when the process has one, such as `xcrun devicectl device process launch --console`, and not when it is `/dev/null`. When Xcode's debugger already mirrors the log to standard error (`OS_ACTIVITY_DT_MODE`), forwarding stays off, so lines appear once. Forwarding drains every stream at exit, so a program that ends at once leaves every line in the log.

## A program that runs long

Every phone program's Ruby holds the main thread (ADR 105), so a program that runs long holds the screen. iOS's launch watchdog ends a program that has not called `UIApplicationMain` within 20 seconds on a device; Android reports one as not responding when an input event waits 5 seconds. The runtime does nothing about it, by design: a program that runs long starts its interface first and does its work on a Ruby thread, as a native app does its work off the main thread. The Simulator ends no program that holds the main thread, which is why `fledge ios run` can run a test suite of any length there.

## Why Fledge's C is a library of its own

Outfit's XCFramework, `OutfittedRuby.xcframework`, and AAR, `OutfittedRuby.aar`, and their files go into a runtime as released, byte for byte, so that the license audit takes them by Outfit's SBOM (ADR 111). Fledge's C therefore can't be linked into Ruby's library. On iOS, the runtime holds it as source, in `FledgeRuby/`: the framework target `FledgeRuby` of the app's project compiles it with Xcode, against the slice's `OutfittedRuby.framework`, into the framework that a host imports, which exports only the embedding API's functions (`runtime/mobile/ios/exports.txt`). Android's is `FledgeRuby.aar`, which holds `libfledgeruby.so`, the embedding API linked against `libruby.so`, and `libfledgerubyexe.so`, the ruby program, with the Java class `org.setdef.fledge.FledgeRuby`. The names are the ones a host that calls the embedding API already uses. `libfledgeruby.so` exports only the embedding API's functions, the JNI functions Java finds by name, and the ruby program's main function (`runtime/mobile/android/exports.map`). Compiling the C in each app's Gradle project instead would need the NDK on every Android developer's computer, while every computer that builds an iOS app has Xcode.

The options weighed for iOS, against ADR 111's rule that the audit takes Outfit's files by Outfit's SBOM and against a host that calls the embedding API by name:

- **The C compiled by a framework target of the app's project,** chosen: a host's `@import FledgeRuby` and `fledge_ruby_run_app` work, the source is the one the runtime was tested with, the audit accounts for it, and writing the project needs no built binary of Fledge's.
- **The C compiled into the app's own target:** a host's `@import FledgeRuby` would find no module, and the app's executable would export the embedding API's names beside its own.
- **A framework of Fledge's built by the runtime, in an XCFramework:** the runtime would hold a binary built by one Xcode, and writing the project would need it.
- **Outfit's files repacked under Fledge's names:** the SBOM lists Outfit's names and SHA-256s, so the audit couldn't match a renamed or relinked file, and each move of Outfit's pin would repack again.

The ruby program is Fledge's own because Outfit's `librubyexe.so` is Ruby's `main.c`: it doesn't run an app's program through Fledge's start or read gems' commands.

The options weighed for iOS, against ADR 111's rule that the audit takes Outfit's files by Outfit's SBOM and against a host that calls the embedding API by name:

- **Fledge's framework in an XCFramework of its own, linked against Outfit's,** chosen: Outfit's files are as released, and a host's `@import FledgeRuby` and `fledge_ruby_run_app` work as before.
- **Outfit's files repacked under Fledge's names:** the SBOM lists Outfit's names and SHA-256s, so the audit couldn't match a renamed or relinked file, and each move of Outfit's pin would repack again.
- **A static library of Fledge's on iOS alone, linked into each app:** the two phones would have two shapes, a library of its own on Android and a static one on iOS.

An extension that Fledge builds defines `ruby_abi_version` itself, as one for a desktop does: a development build of Ruby asks each extension for it (`dln.c`), and Outfit's `libruby.so` doesn't supply it.

## Traps

- **Closures on an iPhone.** iOS ends a process that runs code from a page it made executable. Fiddle's closures work on a device only when the ruby's libffi takes closures from its trampoline table and Fiddle is built with `ffi_closure_alloc`. The Simulator doesn't enforce it, so only a device shows it. `test/integration/mobile_closures_test.rb` checks that the device slice of Outfit's `fiddle.bundle` defines `_ffi_closure_alloc`, which says whether Fiddle was built with it and nothing of the libffi's trampolines.
- **The Android ABIs differ.** `arm64-v8a` runs on phones and `x86_64` on emulators; a build check on one says nothing of the other's libraries.
- **JITs.** Android's Ruby has YJIT and ZJIT, as a desktop's does; iOS's has neither.
- **No bridge returns.** Nothing automated fails when a library of Fledge's for an app to call comes back into a runtime; only review against [what the design answers to](architecture.md#what-the-design-answers-to) catches it (ADR 105).

## What the phone runtimes don't do

- Give an app's Ruby a bridge to Objective-C or Java, an Activity, or a screen.
- Choose a thread by the app's `kind`.
