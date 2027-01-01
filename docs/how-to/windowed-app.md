# Make a windowed app

A windowed app opens windows, through a gem that draws them, such as a GUI toolkit's or a game library's, and is started from a desktop rather than a terminal. Fledge gives it what each desktop expects of such an app: a macOS bundle and disk image, a Windows program that opens no console and a setup program, and a Linux desktop entry, with an AppImage for a project that opts in. This guide makes the console app from [the tutorial](../tutorial.md) a windowed one; the program itself is yours to write with the gem you choose.

## Say that it's windowed

In `fledge.kdl`, set `kind`, and give the app an identifier:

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
publisher "Example, Inc."
copyright "© 2026 Example, Inc."
description "Keeps your notes"
```
<!-- SPDX-SnippetEnd -->

The identifier is how each system tells your app from every other: macOS's bundle identifier, the ID Windows groups the app's windows and shortcuts by, and the name of its Linux desktop entry. Make it a domain you control, reversed, and keep it once people have installed the app. fledge refuses a windowed app without one, and suggests one.

`publisher`, `copyright`, and `description` are optional; [the fledge.kdl reference](../reference/fledge-kdl.md#identity) lists where each system shows them. The version is the one each system shows; quote it.

## Add an icon

Name the icon's files without an extension:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
icon "icons/app"
```
<!-- SPDX-SnippetEnd -->

and put each system's file beside it: `icons/app.icns` for macOS, `icons/app.ico` for Windows, and PNGs named for their size, such as `icons/app-256.png`, for Linux. A build reads only the file for its system, and fails, naming it, when it's missing. [Icon files](../reference/fledge-kdl.md#icon-files) lists every size.

## Build for each desktop

`fledge build` prints the path of the archive, and then of each installer. On a Mac:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge build
/Users/you/cool_app/dist/Cool App-arm64-darwin.tar.gz
/Users/you/cool_app/dist/Cool App-arm64-darwin.dmg
```
<!-- SPDX-SnippetEnd -->

The Mac builds the app for the other desktops too, with their installers, when you add `--target` and the platform:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge build --target x64-mingw-ucrt
/Users/you/cool_app/dist/Cool App-x64-mingw-ucrt.zip
/Users/you/cool_app/dist/Cool App-x64-mingw-ucrt-setup.exe
```
<!-- SPDX-SnippetEnd -->

Linux and Windows do the same, but only a Mac writes the disk image. [Build your app for every platform](every-platform.md) says which computer builds what.

What each desktop gets:

| Desktop | The app | Installers, by default |
| - | - | - |
| macOS | `Cool App.app`, a bundle whose `Info.plist` holds the name, identifier, version, copyright, and icon, signed ad hoc unless you [sign it](signing.md) | `Cool App-arm64-darwin.dmg`, a disk image of the bundle beside a link to Applications |
| Windows | `Cool App.exe`, a Windows GUI program, so no console window opens with it, carrying the icon, version, publisher, copyright, and description as its file properties | `Cool App-x64-mingw-ucrt-setup.exe`, a setup program that installs for the person who runs it, with no administrator, adds a Start menu shortcut, offers a desktop shortcut, and registers an uninstaller in Settings |
| Linux | the program, with `com.example.CoolApp.desktop` and its icons beside it, in the folder | none, or with [`opt-in-components`](../reference/fledge-kdl.md#opt-in-components), `Cool App-x86_64-linux.AppImage`, one file that runs the app on a computer with FUSE 3 (see [Run the AppImage without FUSE](#run-the-appimage-without-fuse)) |

To run the app from a terminal while you work on it, run its launcher there, and your program's output appears in the terminal. On a Mac the launcher is inside the bundle:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ "dist/Cool App-arm64-darwin/Cool App.app/Contents/MacOS/Cool App"
```
<!-- SPDX-SnippetEnd -->

## Run the AppImage without FUSE

A project that opts in gets an AppImage. It mounts the app it holds with FUSE, the Linux feature that lets a program serve a file system, so the computer that runs it needs FUSE 3: FUSE in its kernel, and FUSE 3's `fusermount3` program in `/usr/bin` or on `PATH`, which Debian and Ubuntu install with the `fuse3` package. FUSE 2's `fusermount` alone isn't enough. The AppImage carries the FUSE library itself, so the person needs no libfuse package. Where FUSE 3 is missing, the AppImage doesn't start the app, and prints this message:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```
Cannot mount AppImage, please check your FUSE setup.
```
<!-- SPDX-SnippetEnd -->

To run it there, pass `--appimage-extract-and-run`, or set `APPIMAGE_EXTRACT_AND_RUN` in the environment to any value. The AppImage then unpacks the app into a folder under `TMPDIR` (or `/tmp`), runs it, and deletes the folder when the program exits:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ "./Cool App-x86_64-linux.AppImage" --appimage-extract-and-run
```
<!-- SPDX-SnippetEnd -->

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ APPIMAGE_EXTRACT_AND_RUN=1 "./Cool App-x86_64-linux.AppImage"
```
<!-- SPDX-SnippetEnd -->

Each start unpacks the whole app again. For people whose computers lack FUSE 3, the archive `fledge build` writes runs from its folder once unpacked, and a `.deb` or an `.rpm` installs the app as files (see [Choose the installers](#choose-the-installers)).

## Choose the installers

A windowed app gets `dmg` and `nsis` unless `fledge.kdl` says otherwise, and `appimage` too when its project chooses [`opt-in-components`](../reference/fledge-kdl.md#opt-in-components) in `accept-additional-license-obligations`. Each build makes only those for the app's system, so one list serves every platform. A Windows app gets its setup program on a Mac or Linux too, and a Linux app its AppImage on a Mac or another Linux that has `mksquashfs`, with [`--target`](../reference/platforms.md#build-for-another-platform). One list:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
installers dmg nsis appimage deb rpm
```
<!-- SPDX-SnippetEnd -->

- `appimage` is for a project that opts in: AppImage's runtime links libfuse, under the LGPL-2.1, which only the opt-in runtime contains. A Linux build that lists `appimage` without the opt-in refuses it, before it builds anything, and says which line to write. A build for another system ignores it.
- `deb` adds a Debian package for Debian, Ubuntu, and their relatives, on x86-64 or ARM64 with glibc. It installs the app under `/usr/lib/com.example.coolapp`, with its desktop entry where desktops find it, and depends on the glibc the app needs.
- `rpm` adds a package for Fedora, Red Hat Enterprise Linux, and the systems built from them, which `dnf` installs in the same places. See [The .rpm](../reference/fledge-kdl.md#the-rpm), and what `dnf` says of [an .rpm that nobody signed](install-a-console-app.md#an-rpm-that-nobody-signed).
- `msix` adds an MSIX package, for the Microsoft Store or App Installer. It needs a `windows` node with the package's publisher; see [msix](../reference/fledge-kdl.md#msix).
- `installers` with no values gives none: only the archive.

A Windows app whose files have more than 2,100,000,000 bytes, such as a game with hours of video, is too large for a setup program. fledge writes the `.zip` and the other files, says that it didn't write the setup program, and exits with status 1. Write `installers` without `nsis` for such an app, and hand people the `.zip`. [installers](../reference/fledge-kdl.md#installers) says how the files are counted.

A `license-file` adds a page to the Windows setup program that shows the license before it installs, and goes in a `.deb` as its copyright file and in an `.rpm` as its license. A `homepage` adds links to the setup program's entry in Windows' installed apps, a `Homepage` to a `.deb`, and a `URL` to an `.rpm`.

## Open files

A windowed app can open files and folders a person gives it, from their file manager or by dropping them on it: see [Open files and folders](file-associations.md).

## Ship it with a console program

A windowed app and its command-line tool can share one app folder: see [Ship several programs in one app](several-programs.md). On a Mac, the console programs then live inside the bundle, with a link to each beside it.

## What changes for your program

Nothing in how it runs: it starts as `ruby main.rb` would, with the gems set up. Two things differ from a terminal:

- A person starts it from the desktop, so there is no terminal to show what it prints, and it should show its errors in a window, or write them to a log.
- On Windows, a windowed program has no console. A program that needs one, to print to a terminal it was started from, is a console program. A windowed program can start console programs, and on Windows 11 can [lose one](#console-programs-on-windows-11).

## Console programs on Windows 11

On Windows 11, a console program that your windowed app starts, such as a child `ruby` or a command-line tool, can end with Windows' Ctrl-C exit, `STATUS_CONTROL_C_EXIT`, most often before it prints anything. The same happens to your program under `rubyw.exe`. Ruby reports that exit as SIGINT: `$?.termsig` is `Signal.list["INT"]`, `$?.to_i` is 80386, and `$?.success?` is `nil`, where `system` returns `false`.

Check for it, and run the command again:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
def read_from(*command, attempts: 5)
  output = IO.popen(command, &:read)
  return output unless $?.termsig == Signal.list["INT"] && attempts > 1

  read_from(*command, attempts: attempts - 1)
end

puts read_from("ruby", "-e", "print 6 * 7")
```
<!-- SPDX-SnippetEnd -->

This prints `42`. Windows can end a program after it has done some or all of its work, so run again only a command that is safe to run twice.
