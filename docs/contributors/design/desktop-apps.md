# Desktop apps

This part lays a runtime, a project, and its gems out as an app folder, gives each system the identity it expects, writes the installers and packages, and packs the archive. Its input is everything [Gems](gems.md) and [Runtimes](runtimes.md) produce; its output is the files the CLI prints.

## The pieces

| Piece | Role |
| - | - |
| `Assembly` | builds one app: the folder, `fledge.cfg`, the launchers, signing, installers, packages, notarizing, and the archive, removing everything it wrote if any step fails |
| `Assembly::RuntimeFolder` | an unpacked runtime: its launchers, its tools folder, and the files that move into the app, less what the runtime holds only for compiling gems and [the `.gem` files](gems.md#one-copy-of-each-gem) that only an app that makes others needs |
| `Assembly::FledgeTool` | puts Fledge and its gems in an app's `tools` folder, for `build-tools` ([Fledge in an app](#fledge-in-an-app)) |
| `DefaultContents` | refuses an app, or a phone's project, that holds what only the opt-in may bring ([License audit](license-audit.md#what-an-app-without-the-opt-in-may-hold)) |
| `MacBundle` | a windowed Mac app's bundle: `Info.plist`, links in `Contents/MacOS`, the icon, and the signature, which [Signing](signing.md#sealing-a-mac-bundle-ad-hoc) makes |
| `MacBundle::ProjectKeys` | the keys a project's property list adds to that `Info.plist`, read and checked before the build looks for a runtime |
| `DesktopEntry`, `SharedMimeInfo` | a windowed Linux app's desktop entry and icons, and the definitions of the file types it defines |
| `WindowsResources` | a Windows program's version resources and icon ([Windows resources](#windows-resources)) |
| `Installers` | which installers an app gets on a platform, their file names, and what each needs from the app |
| `Packages`, `Packages::Package`, `Packages::RubyGem`, `Packages::Npm`, `Packages::Wheel`, `Packages::Command` | which packages the project asks for, one package manager's package each, and the commands it installs |
| `Packages::NoBuildGem`, `Packages::GemPage`, `Packages::RepeatableGem` | the gem for computers that the app has no build for, what both of an app's gems say of it, and a gem's file that is the same bytes on every system ([A gem for computers with no build](#a-gem-for-computers-with-no-build)) |
| `Packages::Placeholder` | the one file in `lib` of a gem that holds an app, by which a build knows such a gem ([The sign of a gem that holds an app](#the-sign-of-a-gem-that-holds-an-app)) |
| `Packages::RubyStarter`, `Packages::NodeStarter`, `Packages::ShellStarter`, `Packages::PythonStarter` | the script or module a package starts a program with |
| `Packages::LinklessFolder`, `Packages::SharedLibraries` | the app folder's files for a package that can't hold a symbolic link |
| `InstallScripts`, `InstallScripts::Repository` | the two scripts that install a console app from its releases, and the repository on GitHub that has them ([Install scripts](#install-scripts)) |
| `Dmg`, `Nsis` and `Nsis::Script`, `AppImage` | one installer each, written with that system's tool |
| `Msix`, `Msix::Package`, `Msix::ZipRecords` | the MSIX package: its manifest and contents, and its file ([Writing an MSIX package](#writing-an-msix-package)) |
| `LinuxPackage`, `LinuxPackage::Desktop`, `LinuxPackage::Shell`, `LinuxPackage::Guard`, `LinuxPackage::Origin`, `LinuxPackage::Tree` | what an app is as a Linux package of any format: its name and version, where its files go, how a person reaches it, and the script that keeps it from taking another's place |
| `Deb`, `Deb::SystemLibraries`, `Deb::Tar`, `Deb::Ar` | the `.deb`, which Fledge writes itself ([Writing a `.deb`](#writing-a-deb)) |
| `Rpm`, `Rpm::Metadata`, `Rpm::Needs`, `Rpm::Typelibs`, `Rpm::Relation`, `Rpm::Header`, `Rpm::Payload`, `Rpm::Cpio` | the `.rpm`, which Fledge writes itself ([Writing an `.rpm`](#writing-an-rpm)) |
| `Nsis::Contents`, `Nsis::Capacity` | the files a setup program installs, and whether one can hold them ([An app too large for a setup program](#an-app-too-large-for-a-setup-program)) |
| `Makensis` | fetches the makensis for a Mac or a Linux computer that writes a setup program |
| `Archive` | writes a folder as `.tar.gz` or `.zip`, and lists, reads, and unpacks archives with the system's `tar` ([Archives](#archives)) |
| `Assembly::Record` | the mode and link the build knows of each file it puts in the app |
| `Archive::Headers` | the names, types, modes, and link targets a `.tar.gz` lists |
| `Checksum` | writes the `.sha256` beside each file |
| `CacheTag` | marks the output folder, and recognizes marked folders |
| `Entry` | a file, folder, or link to write into the app at a safe relative path |

## Building the folder

`Assembly` works in a temporary folder inside the output folder, so that the final moves stay on one file system:

1. Unpack the runtime, and move its files into the app's contents: the folder itself, or a Mac bundle's `Contents/Resources`.
2. Write `fledge.cfg`, then the project's entries under `app/`, with the files `AppGems` rewrote (the app's `.bundle/config`, evaluated gemspecs, path gems' compiled files) in place of the project's, then the gems' entries.
3. Place a launcher for each program: the runtime's `launcher`, or `launcherw` for a windowed Windows program, renamed for the program. On Windows, apply each program's version resources; on Linux, a windowed program's desktop entry.
4. For `build-tools`, add Fledge to `tools`. Sign, and finish the Mac bundle.
5. Write each installer and package, notarize, and pack the archive.

Every entry is written through `Entry#write_into`, which refuses a path that leaves the app and a write through a link, and `Assembly#add` refuses to overwrite anything the runtime already holds. A name that collides with the runtime's files, with `app`, with `fledge.cfg`, or with `tools`, is refused before anything is written. A symbolic link can't go in a Windows `.zip`, so one is refused there.

## Identity on each system

One `Identity` feeds every system's idea of an app:

| Value | macOS | Windows | Linux |
| - | - | - | - |
| name | bundle name and executable, `CFBundleName`, `CFBundleDisplayName` | `NAME.exe`, `ProductName`, `FileDescription`, Start menu shortcut, install folder | the program's file, the desktop entry's `Name`, the AppImage's `AppRun` |
| identifier | `CFBundleIdentifier`, the bundle's signing identifier | the AppUserModelID of the process and its shortcuts, the uninstall key, the ProgIDs, the MSIX name by default | the desktop entry's and icons' file names, the `.deb`'s and the `.rpm`'s package name, lowercased |
| version | `CFBundleShortVersionString` and `CFBundleVersion` | file and product versions, four numbers | the `.deb`'s and the `.rpm`'s version, prereleases after `~` |
| icon | `NAME.icns` in the bundle | the `.exe`'s icon, the installer's icon | `share/icons/hicolor/SIZE/apps/IDENTIFIER.png`, the AppImage's `.DirIcon` |
| file associations | `CFBundleDocumentTypes`, ranked Alternate | Open with entries and a folder verb, written by the setup program; file type associations in the MSIX manifest | the desktop entry's `MimeType`, and shared-mime-info definitions |

The launcher is the same program in every app: each app's details live in `fledge.cfg` beside it, so nothing of one app is compiled into it (ADR 001). What Assembly changes in an app's copy, before signing it, is what each system reads from the file itself: on Windows, `WindowsResources` writes the version resources and icon. On macOS the launcher, renamed, is the bundle's executable; the bundle's `Contents/MacOS` holds links to the runtime's folders in `Contents/Resources`, so the launcher finds its `fledge.cfg` and Ruby beside it, as on other systems. A console program in a windowed Mac app's project lives in `Contents/MacOS` too, inside the bundle's signature, with a link to it at the top of the app folder.

## Windows resources

Fledge writes a program's resources itself, so that any computer can write them, and one app's bytes don't depend on which did. `Executable` reads the program's headers, `Tree` its resource section, `VersionInfo` and `Icon` make the new resources, and `Executable` writes the tree as a section after the last one. No other section moves, so nothing that points into the program changes, and the old resource section stays, unused, as `.rsrc_o`. The code is ported from Ocran's.

Traps:

- **It runs before signing.** A signature follows the last section, so a signed program can't be rewritten whole, and is refused, as is one with anything else there.
- **It reads only what Fledge's launchers have:** PE32+, and resources with numbers for types, IDs, and languages.
- **A program's numbers are those its version begins with** (3.4 of `3.4rc1`), while `WindowsResources.numbers`, which the setup program and the MSIX package take, ends at the first part that isn't all digits (3).

Options that lost:

- **A dependency on the ocran gem.** Its class for this isn't part of its public interface, and the gem would bring a whole packager into Fledge.
- **[resedit](https://github.com/jet2jet/resedit-js),** which needs Node.
- **[rcedit](https://github.com/electron/rcedit),** which calls Windows' `UpdateResource`, so runs on Windows alone, and whose repository is archived. Keeping it for builds on Windows would leave two writers whose results could differ.

## Installers

`Installers.formats` picks, from `fledge.kdl`'s list or the default, those whose system is the platform's (a `.deb` and an `.rpm` also need a glibc platform that Debian and Red Hat have a name for), and for a console app only those two, when the list has them. Each installer takes the finished app folder and writes one file beside it, named `BASE` plus its suffix:

- **`Dmg`** stages the bundle and a link to `/Applications`, and runs `hdiutil create`, retrying while the volume is busy.
- **`Nsis`** writes a script for NSIS's Modern UI and compiles it with the `makensis` in the runtime's tools, or on macOS and Linux with [Fledge's build of it](#a-setup-program-written-on-macos-or-linux), with bzip2's compression module, or LZMA's for a build on an opt-in runtime (`Nsis::COMPRESSOR`, `Nsis::OPT_IN_COMPRESSOR`; the runtime holds the stub of the one its builds use): a per-user install under `%LOCALAPPDATA%\Programs`, with no elevation, an uninstaller registered under `HKCU`, shortcuts carrying the AppUserModelID, Open with registrations that take no default, and, for a `central` Visual C++ runtime, a section that downloads and runs Microsoft's Redistributable when a DLL is missing. A new version runs the old uninstaller first.
- **`AppImage`** copies the folder to an AppDir with `AppRun` and the icon, runs `mksquashfs` with the opt-in runtime's AppImage runtime as the image's head, and honors `SOURCE_DATE_EPOCH`. It leaves out extended attributes, which are the building computer's. `Installers.check` refuses it in a Linux build whose project hasn't opted in, before the build looks for a runtime, since the default runtime has no AppImage runtime.
- **`Deb`** lays the app out under `/usr/lib/` and the package's name, as `LinuxPackage.layout` says ([A console app's `.deb`](#a-console-apps-deb)), adds its documents and control file, and writes the package. Its `Depends` is the glibc the build recorded, what `dpkg-shlibdeps` finds for the listed system libraries, the typelibs' `gir1.2-` packages, and `deb-depends`.
- **`Rpm`** lays the app out as the `.deb` does, by the same `LinuxPackage.layout`, and writes the package. It requires the glibc the build recorded, the libstdc++ that the compiled files need, the listed system libraries, the typelibs' packages, and `rpm-depends`.
- **`Msix`** writes the package manifest, and gives it, the logos, and the folder's files to `Msix::Package`, which dates every entry by `SOURCE_DATE_EPOCH`, or else `RepeatableTarGz::TIME`. An unsigned package gets the OID Windows requires of one, unless `fledge.kdl` turns it off.

### An AppImage away from its system

A Mac, and a Linux of another processor or C library, writes an AppImage as the app's Linux does, with the `mksquashfs` the developer installs and the AppImage runtime of the target's runtime. `CrossBuild` looks for `mksquashfs` on `PATH` before the build starts, so that a listed AppImage that can't be written stops it before anything is downloaded. A Windows computer can't: `mksquashfs` takes each file's mode from the disk, and NTFS doesn't store an executable bit.

Options that lost, for writing the image with no `mksquashfs`:

- **A SquashFS library in Go or Rust** ([KarpelesLab/squashfs](https://github.com/KarpelesLab/squashfs), [go-diskfs](https://github.com/diskfs/go-diskfs), [backhand](https://github.com/wcampbell0x2a/backhand)): each needs a program around it, which Fledge would build, publish, and keep for every computer that builds.
- **`gensquashfs`,** of squashfs-tools-ng (GPL-3.0-or-later): one more program for the developer to find, where Linux developers have `mksquashfs` already.
- **Publishing `mksquashfs`** with Fledge's releases: Fledge would distribute a program under the GPL.

### Writing an MSIX package

`Msix::Package` writes a package on every system, Windows included, with no tool of Microsoft's: a ZIP whose names are [Open Packaging Conventions](https://learn.microsoft.com/en-us/windows/win32/opc/open-packaging-conventions-overview) part names, with `AppxBlockMap.xml` ([Microsoft's schema](https://learn.microsoft.com/en-us/uwp/schemas/blockmapschema/element-blockmap)) and `[Content_Types].xml`. Every computer writes one, so a build for another platform does too (`CrossBuild::ANYWHERE`). `signtool` signs it on Windows. Only Windows judges a package, so CI's Windows legs install them, unsigned and signed (`.github/scripts/check-msix.ps1`).

Traps:

- **The block map is of compressed blocks.** Each 64 KiB of a file is deflated up to a full flush, and the block map gives each block's compressed size, so that Windows can expand one without those before it. The bytes that end the stream are in no block's size.
- **A part's name is percent-encoded, and the block map's name isn't.** A space is `%20` in the ZIP and a space in the block map, which also separates folders with `\`. `[Content_Types].xml` keeps its brackets.
- **Windows' file names ignore case,** so two files of an app built on Linux that differ only in case are refused.
- **The bytes rest on zlib,** as a `.deb`'s do.

Options that lost:

- **The Windows SDK's `makeappx`,** on Windows. A developer would install the SDK for one installer, and the package built on Windows would differ from the one built elsewhere, with two writers to keep installable.
- **rubyzip,** which writes Fledge's other ZIPs. It compresses what it is given itself, as one stream, with no flush between blocks, and it takes no bytes compressed already, so `Msix::ZipRecords` writes the records.
- **[Microsoft's MSIX SDK](https://github.com/microsoft/msix-packaging)** (MIT): its releases hold no build of it, its latest commits are of its pipeline and its owners, and it vendors OpenSSL 1.1.1.
- **Storing every file uncompressed,** which rubyzip can write, and which makes an app's package about as large as its folder.

### Writing a `.deb`

Every computer writes a `.deb`, so a build for another platform does too (`CrossBuild::ANYWHERE`). Fledge writes it as [deb(5)](https://manpages.debian.org/trixie/dpkg-dev/deb.5.en.html) describes it, on every system, Linux included, so that an app's package has the same bytes wherever it is built. Every time in it is one, `SOURCE_DATE_EPOCH`'s or else `RepeatableTarGz::TIME`, so that it has the same bytes whenever it is built. `LinuxPackage::Tree` takes each file's mode and each link from what the build knows ([Archives](#archives)), since a Windows disk keeps neither, and `Deb::Tar` writes the two tars.

Traps:

- **dpkg refuses pax headers,** which Fledge's `.tar.gz` archives have for a long name or one outside ASCII: "unsupported PAX tar header type 'x'" (dpkg 1.23.7). `Deb::Tar` writes GNU's long-name records. `dpkg-deb --contents` lists a package with pax headers without a complaint, so only installing one shows that dpkg takes it.
- **Every entry has one time,** so an installed file's time doesn't say which version it is from. A cache that keys on a file's time and size alone would keep an old entry across an upgrade.
- **The bytes rest on zlib.** Another zlib can compress the same input to other bytes, so the promise holds for the Fledge app, whose Ruby carries its zlib.

Options that lost:

- **`dpkg-deb`,** which a Mac and a Windows computer don't have, and whose compression and order differ by version and distribution.
- **[fpm](https://github.com/jordansissel/fpm),** which writes a `.deb` by running `tar` and `ar`, so its bytes are the computer's, and reads modes from the disk.
- **xz or zstd,** which make a smaller package than gzip: Ruby's standard library writes neither.
- **Writing a `.deb` through `dpkg-deb` on Linux and Fledge's writer elsewhere,** two writers whose packages differ.

### A console app's `.deb`

A windowed app is reached from its desktop, so `LinuxPackage::Desktop` names the package for the identifier, which no distribution's package shares by chance, and moves the app's `share` into `/usr/share`. A console app is reached by typing, and needs no identifier, so `LinuxPackage::Shell` names the package for the command, which is the name a person would give `apt`, and links each command from `/usr/bin`. An app of several commands has no one command to be named for, so its package has the app's name. A package's name is what `apt` and `dnf` upgrade by, so it mustn't move when a developer reorders, adds, or renames programs: naming it for the first program lost for that. The launcher finds its folder through `/proc/self/exe`, so a link is all it takes, and the link is relative, as Debian Policy 10.5 asks within `/usr`. The commands are the ones `Packages::Command` gives the other packages, so a person types one word however they installed the app.

The cost of the command's name is that another program can have it, and `dpkg` by itself refuses only a path that another package lists as the same string. It replaces, without a word, an alternative's link such as `/usr/bin/awk`, a file that no package owns, and, on Debian 12 and Ubuntu 22.04, `/bin/grep`, since `/bin` is `/usr/bin` there; and to `apt` a distribution's `hello` with a lower version is one to upgrade (all read by installing probe packages in containers). So the package has a `preinst` (`LinuxPackage::Guard`), which `dpkg` runs before it unpacks, and which refuses in those cases. It can't know of a distribution's package that isn't installed, since a build has no index of any distribution's packages and a maintainer script has no business asking `apt` for one; the reference warns of it.

Since a distribution's package, another developer's app, and an older version of this one all look alike to `dpkg` and rpm, `LinuxPackage::Origin` says which installed package of the name is this app. It takes the publisher from the package manager's record (`Maintainer`, `Vendor`), which a package that Fledge didn't write has too, and the script needs it to say whose that package is. Neither format has a field for an identifier that both package managers answer for, so the package keeps its app's in `/usr/share/PACKAGE/identifiers`, outside the app's folder. Every program's identifier is in it, since which program is the main one can change between versions.

The other package's publisher is somebody else's text in a script that runs as root, so no shell reads it as anything but the value of a variable, and the script prints it with `printf`, less the characters that a terminal acts on.

The package needs a description and a publisher, as `Packages::RubyGem` does, and no more, since Debian asks for no license field or homepage. `apt show` prints every field of the control file, so `License`, which Debian Policy doesn't define, is one when the project gives a license. A windowed app's package has neither the script nor the field.

Options that lost:

- **Naming the package for the identifier,** as a windowed app's: nobody would guess `com.example.greet` when they type `greet`, and a console app has no identifier.
- **A prefix, such as `fledge-greet`,** to keep clear of distributions' names: the same.
- **A `fledge.cfg` in the installed folder** as the mark of this app: every Fledge app has one, so it takes another developer's app for this one.
- **The identifier in a field of `control`** and in an rpm `Provides`: two mechanisms, and a second name for the package among rpm's.
- **`Conflicts`** on the names: a package can't conflict with its own name, and a command says nothing of which package has it.
- **The app's folder on `PATH`,** from a file in `/etc/profile.d`: it applies to new login shells alone, and puts what the folder holds beside the commands.
- **A shell script in `/usr/bin`** that runs the program: one more process, and the person's `PATH` decides its shell.
- **Links in `/usr/local/bin`:** Debian Policy 9.1.2 keeps it for the administrator.

### Writing an `.rpm`

Every computer writes an `.rpm`, in version 4 of [rpm's format](https://github.com/rpm-software-management/rpm/blob/master/docs/manual/format_v4.md), which rpm 4.14 on Enterprise Linux 8 and rpm 6 on Fedora both install. `Rpm::Payload` writes the files, `Rpm::Metadata` says what the package is and what is in it, and `Rpm::Header` lays that out by rpm's tags. What the package installs, its name, and its script are the `.deb`'s, from `LinuxPackage`, so an app is the same thing to a person on either family of systems. The modes, links, and one time come from what the build knows, as the `.deb`'s do.

The two formats differ in what a package can ask for. Debian's packages don't say which libraries they have, so a `.deb` needs `dpkg-shlibdeps`, on a computer that has the libraries. Red Hat's and Fedora's packages provide each library by its soname, such as `libgtk-3.so.0()(64bit)`, and each symbol version of it, so `Rpm::Needs` asks for the names in `fledge.kdl` and reads nothing of the computer that builds. That is also why an `.rpm` can require a libstdc++, and a `.deb` doesn't.

Traps:

- **A package can't ask for a typelib by its path.** `dnf` on Fedora 45 and on Enterprise Linux 10 doesn't read the lists of the files in packages unless a person asks it to, and refuses the package. No package of theirs provides a name for its typelibs. So `Rpm::Typelibs` has the packages of the typelibs that ruby-gnome loads, and the build names any other.
- **A folder that no package has stays behind.** rpm removes only the folders that a package lists, so the package lists each one but those of Red Hat's `filesystem` package, the icon theme's among them. rpm lets packages share a folder when its owner and mode are the same.
- **`rpm -i` on Fedora 45 refuses a package that nobody signed,** and `dnf` there installs it, with a warning. A test that uses `rpm` alone doesn't show what a person sees.
- **rpm replaces a file that no package has,** without a word, as `dpkg` does. `LinuxPackage::Guard` is the package's `%pre` script for that reason. rpm gives it the number of packages of its name that there will be, where `dpkg` gives a word.
- **A 32-bit count holds the archive's size.** rpm has larger tags and another archive format for packages of 4 GiB and more. Fledge refuses such an app.
- **The bytes rest on zlib,** as a `.deb`'s do.

Options that lost:

- **[nfpm](https://github.com/goreleaser/nfpm)** (MIT), a Go program that writes the package with no tool of rpm's, and the same bytes on each system. It lost because Fledge would pin a build of it for each kind of computer that builds, and download it before the first `.rpm`. It can sign a package with an OpenPGP key, which Fledge's writer can't (`rpm/rpm.go` and `internal/sign/pgp.go`, read at commit 849f51b). It also expands `$NAME` from the environment in the text it is given, so a description of "Costs $5" loses its number (`nfpm.go`). Fledge could likely work around that, though nobody has tried.
- **[rpm-rs](https://github.com/rpm-rs/rpm-rs)** (Apache-2.0 or MIT), a Rust library that writes and signs packages: no gem binds it. Revisit if one does.
- **`rpmbuild`,** which a developer would install, and which writes its version and the computer's name into the package.
- **[fpm](https://github.com/jordansissel/fpm),** which writes an `.rpm` by running `rpmbuild`.
- **The gems for RPM:** [arr-pm](https://github.com/jordansissel/ruby-arr-pm) reads packages and can't write one, and `rpm`, `rpm2`, and `ruby-rpm` bind rpm's C library.
- **[rpmpack](https://github.com/google/rpmpack)** (Apache-2.0), a Go library: Fledge would build and publish a program around it.
- **Signing the package.** It takes OpenPGP, which Ruby's standard library doesn't have, and `rpmsign` signs a finished package.
- **Asking for every library that a compiled file needs,** as `rpmbuild` does. A gem's file that the app never loads would then stop an install.

### A setup program written on macOS or Linux

Every computer writes a setup program (`CrossBuild::ANYWHERE`). A setup program is NSIS's stub, which runs on Windows, with the script and the files that makensis compiled and packed. The stubs, plug-ins, headers, and Modern UI come from NSIS's release for Windows, in the Windows runtime, on every computer. Only `makensis` has to run where the app is built, and NSIS releases it for Windows alone. `Makensis` fetches the one that Fledge builds for the computer ([Runtimes](runtimes.md#makensis-for-macos-and-linux)) before the build writes the app, and hands `Nsis` its path.

From the same files, every makensis writes the same bytes, so what installs from Windows' build installs from the others. CI holds them to that ([Project tools](project-tools.md#setup-programs)). One order differs: a file name with a character past U+FFFF, such as an emoji, sorts before U+FF21 on Windows and after it elsewhere, so an app with both gets other bytes, and installs the same files.

The script has makensis leave file times out of the setup program (`SetDateSave off`). makensis would otherwise record when the build wrote each file, and it doesn't read `SOURCE_DATE_EPOCH`. An installed file is therefore dated when the setup program installs it. A `.deb`, an `.rpm`, and an MSIX package record the build's one time because their formats have a time for each file.

Options that lost:

- **Dating each file by the build's one time before makensis reads it,** as a `.deb` and an MSIX package are dated. Every version's files would be dated October 26, 1985 unless `SOURCE_DATE_EPOCH` is set, so a program that compares a file's size and time, to back it up or to reuse what it cached, would take a changed file of the same size for the old one. It also takes a second copy of the app's folder, or changes the times in the folder the developer gets.
- **Dating them only when `SOURCE_DATE_EPOCH` is set.** It takes that copy too, for a setup program that has the same bytes without it.

Traps:

- **makensis crashes in the C locale** on a file name outside ASCII, so `Nsis` runs it with `LC_CTYPE=C.UTF-8` and no `LC_ALL`.
- **A path that makensis opens is quoted otherwise than a string it compiles.** It reads `$$` as one dollar sign in a string, and as two in a path (`Quoting#host_file`).

### An app too large for a setup program

A build goes on without one installer in one case: the app's files don't fit in a setup program. `Assembly` asks `Installers.too_large` once the app's folder is finished, before it writes any installer, and leaves that installer out of those it writes. Nothing is rescued, so a failure of makensis, or of any other step, still removes everything. The CLI prints the paths of what was written and then raises, which gives the message and the exit status that any failed build has.

The answer comes from the sizes of the files, never from makensis. A solid setup program has one block of data with every file in it uncompressed, and NSIS places things in that block with signed 32-bit numbers, both in makensis and in the setup program as it installs. So the size that counts is known before anything is compressed.

makensis can't be asked instead:

- **Its words don't tell size from other failures.** For a file of 2,147,483,647 bytes it ended without a word, on Windows and on macOS. What it says of a block that is too large, `Internal compiler error #12345`, is also what its source has for a temporary file that it can't make.
- **It can succeed.** With random files of 2,146,741,824 bytes together, makensis on Windows exited with 0, and the setup program it wrote exited with 2 and installed nothing. With random files of 1.2 GB and 1.3 GB, the build of it for macOS exited with 0 and wrote a setup program of 1.2 GB, which can't have both. Windows' build of it failed on those.

`Nsis::Capacity::MOST` is below the 2,147,483,647 bytes that those numbers reach. The script, the plug-ins, and the uninstaller take some of that space, about 110 bytes for each file in an app of 50,000. The setup program itself has to stay below it too, and files that don't compress come out larger: random files of 2,100,000,000 bytes together made a setup program of 2,128,875,504 with LZMA, 1.4% more, and bzip2 added half a percent. That one installed every byte of them on Windows, as did one of 2,113,929,216 bytes of files with bzip2. makensis keeps one copy of files with the same contents, so `Nsis::Contents` counts them once. It compares contents only when the sum is over the limit, and then only of files that have the same size.

Options that lost:

- **Rescuing makensis's failure and reading its output,** for the two reasons above.
- **Going on after any failure of makensis.** A build whose signing command failed would leave an archive that looks finished.
- **Writing the archive before the installers, and keeping it when one fails.** The same, and on a Mac the archive has to hold the bundle that is notarized with its disk image.
- **The exact limit.** It depends on the size of the compiled script and of the signed uninstaller, which only makensis knows once it has run, and a build that got it wrong would write a setup program that doesn't install the app.
- **Compressing each file by itself,** which NSIS can do. The block then holds compressed files, so more would fit, and no build could tell beforehand whether an app does. Every other app's setup program would be larger.

### A library the app ships, in a `.deb`

An app can ship a shared library that a gem's compiled file needs: a runtime on Outfit's ruby ships `lib/libruby.so.4.1`, and an extension that mkmf builds lists it among the libraries it needs. No Debian package provides that library, so `dpkg-shlibdeps` can't find a `shlibs` or `symbols` file for it, and stops with "no dependency information found" (dpkg 1.22.6's `dpkg-shlibdeps`, read on Ubuntu 24.04). It lets that pass only when it found the library inside the package being built, and it searches a file's RUNPATH first: mkmf's RUNPATH lists the folder where `fledge build` unpacked the runtime, which holds a copy of libruby outside the package.

`Deb::SystemLibraries` writes a `debian/shlibs.local` in the folder where it runs `dpkg-shlibdeps`, with a line for each library in the app that has a SONAME, other than those `fledge.kdl` lists, giving it an empty list of dependencies. `dpkg-shlibdeps` reads that file before any other source, wherever it found the library, so a shipped library adds nothing to `Depends`, which lists packages only for the libraries listed in `fledge.kdl`. The file stays in the work folder and never ships in the package.

Without `dpkg-shlibdeps`, the package's `Depends` lacks those libraries' packages, and the build names the libraries, which the developer lists by package in `deb-depends`. A `dpkg-shlibdeps` that fails stops a build on a computer of the app's platform, whose libraries it reads. A build for another platform, whose computer may lack them, goes on and says why it failed. Reading Debian's indexes for them lost: an answer is for one release and one processor, and the oldest version that will do is only in each library's own package.

Options that lost:

- **Relying on the `-l` folders alone.** `Deb::SystemLibraries` passes `-l` with the folder of every compiled file, so `dpkg-shlibdeps` finds a shipped library in the package, but only when no RUNPATH it searches first leads to a copy elsewhere. mkmf's does, and so can a precompiled gem's file whose RUNPATH lists a folder of the build computer that holds a library of the same name.
- **`--ignore-missing-info`.** It would also pass a library of the distribution whose package has neither file, and leave that package out of `Depends` without a word. `dpkg-shlibdeps`'s manual discourages it.
- **`-e` for every compiled file.** It doesn't change where `dpkg-shlibdeps` finds the library, so the build would stop the same way, and `Depends` would gain the package of every library of the distribution that any of the app's files needs, where it lists only those in `fledge.kdl`.
- **A `DEBIAN/shlibs` file that lists the app's package for each shipped library, and `-x` to keep the package from depending on itself.** dpkg installs that file with the package, and `dpkg-shlibdeps` reads an installed package's file when it builds any later package on that computer, so the app would offer its private copy of libruby to them as a library to depend on.

## Packages

A package is the signed app folder inside a package manager's format, with a starter for each command, so that what a person installs is what they would have unpacked. Packages are written where installers are, and `Packages.check` asks every package whether its registry can take it before the build compiles anything.

A starter that can't start the app exits with 127 or 126, as `env` does, so it looks at the program before it hands it to the system: a shell runs an empty file and succeeds, and Node before 26.1 aborts when `execve` fails. The npm starter can't foresee every refusal. The options that lost, for those Nodes: waiting for the app, which keeps Node running beside every app on Node 22 and 24; and `execve` of `/usr/bin/env` with the program, whose messages don't say what to do.

The gem is written by RubyGems' `Gem::Package`, from a copy of the folder in the build's work folder, and checked by RubyGems' `Gem::SpecificationPolicy`, so that a refusal is RubyGems' and not a copy of its rules. `Gem::Package` reads each file relative to the current folder, so the build changes folder while it writes one, which only a process that builds one app at a time can do. The options that lost: `gem build` in a subprocess, which would need a gemspec written to a file and a Ruby found to run it, and writing the gem's tar files directly, which would make the format Fledge's to carry.

The wheel is written by rubyzip, since Ruby's standard library writes no ZIP, with no data descriptor, which PyPI refuses. Two choices shape it, one for each system the command runs on:

- **On macOS and Linux, the app is in the wheel's data, which pip puts in the environment's `lib` folder, and each command is a shell script in its scripts.** The script becomes the app with `exec`, and follows the links that pipx and uv make to it, with no tool but `readlink`. An entry point, a command pip makes from a Python function, lost: it starts Python first, which sets `LC_CTYPE` in a C locale (PEP 538) and ignores `SIGPIPE`, and the app would get both. The app outside `site-packages` also keeps pip from compiling a project's `.py` files.
- **On Windows, the app is in a Python package, and each command is an entry point,** since pip writes the `.exe` a person runs for an entry point alone, and the package's folder is the one place its function can find from any install.

npm's packages are tarballs that Fledge writes with RubyGems' tar header and Ruby's gzip, so that the main package is the same bytes from every platform's build: the gzip header's time is fixed and its system byte is unknown. The options that lost: `npm pack`, which leaves out what a gem's `.gitignore` lists, and would make a build need Node; RubyGems' tar writer, which stamps each entry with the time of the build; and a command that merges the platforms' builds into one main package, one more step to learn and run.

### The sign of a gem that holds an app

A build of another app has to know a gem that Fledge wrote ([Gems that hold an app](gems.md#gems-that-hold-an-app)), and those that people have published can't change. The sign is the gem's one file in `lib`, which every release that writes gems has put there: its path has the gem's name in it, and its text begins with `Placeholder::MARK`. `Placeholder` both writes the file and looks for it, so a change to what it writes stands beside what reads the older gems.

`Gem::Package` gives a gem's list of files without reading them, so a gem that is a library costs one look at that list. The text settles it for a library that has a file of that name.

Options that lost:

- **A key in the gem's metadata,** which is made for this. No gem that is published has one, so the file would have to be looked for too.
- **`fledge.cfg` in `libexec`.** It shows that an app is there and not that Fledge wrote the gem: a library's gem may carry an app that it starts, and can be required. Where the file is also depends on how an app is laid out.
- **The first lines of a command in `exe`.** An app can have several, under names of its developer's, so every command of every gem would be read.
- **A gem with a `ruby` in it, or one of many megabytes.** Neither shows who wrote it, or that it has no library.

`NoBuildGem`'s gem doesn't have the sign, since it holds no app.

### A gem for computers with no build

Bundler locks a platform only when every gem of the project has a version for it, so an app with gems for platforms alone couldn't be in a project that locks `ruby`, as a phone's does. `NoBuildGem` writes the gem for `ruby`, whose `extconf.rb` says what to do and fails. RubyGems runs a gem's `extconf.rb` before it writes the gem's commands, so a stopped install leaves none.

Traps:

- **It can't say which platforms have a build, or whether this computer's does.** Every platform's build writes the same file, and no build can tell what the developer publishes. Bundler also takes the gem where a build exists, for a lockfile that has `ruby` and lacks the computer's platform. So the message has a command that answers it, and what to do in either case.
- **It runs on the Ruby of whoever installs it,** which can be old and lack what an extension needs. Debian and AlmaLinux package `mkmf` apart, so the script never requires it.
- **RubyInstaller stops first where MSYS2 isn't installed.** It looks for MSYS2 before RubyGems installs any gem with an extension, and only an extension runs code of the gem's while it is installed.
- **Its bytes are held to be the same in two places.** `RepeatableGem` takes the writer's system out of the gzip headers, which is where Ruby on Windows differs, and `ReleaseFiles` refuses a release whose legs wrote different files.

Options that lost for stopping the install:

- **A version of Ruby or RubyGems that nobody has, as the gem's requirement.** Bundler then refuses to lock `ruby`, which is what the gem is for.
- **A dependency on a gem that doesn't exist.** The same.
- **A command that says it.** The install succeeds, and leaves the command.

Options that lost for the platforms:

- **`extconf.rb` asking the gem server.** People don't expect a request from a gem whose install fails, and it can't answer offline, or for a server that only a `Gemfile` lists.
- **Every platform that Fledge builds for, or that `Gemfile.lock` lists.** Neither is what the developer published.
- **The gems that are in the output folder already.** The file would differ with the computer and the order of the builds.
- **A list in `fledge.kdl`,** as npm's `platforms` is. npm needs its list to choose a package, and this would be a second one, for a line of text, that goes wrong when a platform is published later.

## Install scripts

`InstallScripts` fills in `install.sh` and `install.ps1`, whose sources are in `lib/fledge/install_scripts`. They are written with the packages, but not from the app's folder, so a Windows computer writes them for every platform. They run on computers of people who never saw them, with tools of any age, and this is what shapes them:

- **Every build writes the same bytes,** so a script has nothing that one platform's build alone knows. The glibc that a gem's compiled files raise is such a fact, and `install.sh` reads it from the unpacked app's `fledge.cfg`. A change to that line in `Assembly.launch_config` is a change to the script, and `test/integration/install_sh_test.rb` fails without it.
- **Nothing runs before all of a script has arrived.** The whole of `install.sh` is in one pair of braces, and `install.ps1` ends with the block that it runs. The options are before that block, since a script that is cut after it would otherwise run without them.
- **A version is unpacked beside the one before it,** and a script that is stopped leaves a command that works. On macOS and Linux, `mv` renames each command's link over the old one, from a link made beside it, since a rename from another file system is two steps. On Windows, the folder on the `Path` is a junction, `current`, made under another name first. Windows can't rename one over another, so for a moment between two calls there is none.
- **The app's Ruby starts once before the switch.** The checks of the system's version give the better message, and this catches what they can't foresee, such as a folder that programs can't run from, or a Linux with its loader elsewhere.
- **It replaces only what it put there.** The first line of `uninstall.sh`, or of `uninstall.ps1`, says from which repository the folder's app came, and a command's link has to lead into that folder. What a script deletes it finds by name: a folder in the app's folder whose name ends as a build's does, with an app's folder in it. It follows no link or junction to find one.
- **One repository has one app,** since a release has one `install.sh`. So the address says which app a folder has, and the names can change: the app's folder has the command's name, or the app's when there are several. A folder under `~/.local/opt` or `%LOCALAPPDATA%\Programs` that is named as its first line says, from these releases, is the app under an earlier name, and is removed once the new one has started. A folder that a person chose is named for something else, so it is left alone.
- **Two runs can overlap.** Each unpacks into a folder that it alone makes, and marks it, with its process ID on macOS and Linux and with an open file on Windows, so that the other doesn't take it for an old version.

Options that lost:

- **GitHub's API,** to learn the newest release: it takes 60 requests an hour from one address, which a company or a CI service shares. `releases/latest` redirects to the newest one's tag.
- **The version written in the script:** a copy that a developer puts on a website, or a person keeps, would go on installing that version, and Fledge doesn't know how the developer tags one.
- **Writing the folder into `~/.zshrc` and its like:** those are the person's files. Windows has one place for it, the user `Path`, which installers write to, and changing that without harm takes several lines of PowerShell, too many to paste.
- **Replacing the app's folder in place:** two renames, with no app between them, and on Windows any program that has a file of it open stops the first.
- **A `current` link on macOS and Linux:** no command that both have replaces a link to a folder in one step.
- **The x64 build on an ARM64 Windows with no build of its own:** the developer lists what they publish for, and hasn't said that they tried it there.
- **A line of `rm` that removes the app:** it would have to name the version's folder, which each upgrade changes, or delete the whole folder with what a person added to it, and it can't tell whether another program's command has taken the place of the app's.

Traps:

- **Windows PowerShell 5.1 comes with Windows, and PowerShell 7 doesn't,** so 5.1 has to run the script. Its `New-Item -Value` reads brackets as a wildcard. `Get-Content` in a pipeline keeps its file open while `iex` runs, so the line that removes the app reads the file in parentheses.
- **`exit` closes the terminal** of a person who runs `install.ps1` with `iex`. It throws.
- **zsh has variables of its own,** such as `commands` and `status`, that a script can't use under those names.
- **BusyBox's `wget` and GNU's** differ in their options and in how they say that a file isn't there, and GNU's tries 20 times unless told.
- **A script killed outright** leaves the version that it was unpacking in the app's folder, until the next run or `uninstall` script takes it away.

## Archives

Fledge writes both formats itself, so that a macOS or Linux app's archive is right even when written on a disk that keeps no executable bit and takes no symbolic link, as NTFS keeps and takes neither. So a file's bytes come from the app's folder, and its mode and each link from what the build knows:

- **The runtime's files** have what the runtime's archive lists for them. `Archive::Headers` reads its headers, and `Assembly::RuntimeFolder`, which unpacks it and moves its files, says where they went. Unpacking stays `tar`'s.
- **What the build adds** has its `Fledge::Entry`'s: the project's files, the gems', the desktop entry, Fledge's in `tools`, and a Mac bundle's links.
- **What has no entry,** such as `Info.plist` and a signature, is a file of mode 0644 that nothing needs to say.

`Assembly::Record` collects them as the build goes, and `Archive::Members` lays them over the folder. A link the disk has and the record lacks stops the build, since a step that made it did not record it, and `AssemblyTest` holds an archive to the folder's modes and links on macOS and Linux, where the disk keeps them.

A `.tar.gz` is ustar with a pax header for what ustar can't say: a path too long for its two fields, or one outside ASCII. A `.zip` holds files and empty folders, with UTF-8 names, and no link or mode: it is a Windows app's, which has neither, and rubyzip would record the modes of a computer that has them, so the app's archive would differ by where it was built.

### A build on Windows for macOS or Linux

NTFS keeps no executable bit, and Windows lets only some accounts make a symbolic link, so a Windows build of a macOS or Linux app never asks its disk for either. It unpacks the runtime without its links and writes none of the project's, and the archive takes both from the runtime's headers and from the entries, as `Archive::Members` adds a recorded link the disk lacks. `Disk` is where an entry read from the project or from a gem's folder gets its mode: `Disk::FromGit` asks git's index, the one place a Windows checkout keeps them. The packages are written from the folder, so such a build refuses them.

Options that lost:

- **Making the links, and failing for an account that can't.** A developer would have to turn on Developer Mode, though the archive, which is what ships, needs no link on disk.
- **Executable files by their first bytes** (`#!`, ELF, or Mach-O). The app would differ from one built on Linux wherever a script's bit and its first line disagree.
- **A list of executable files in `fledge.kdl`,** a second copy of what git records.
- **Writing the packages from the record of the build's entries** instead of from the folder, which would give each package's writer the record too. It can be added without changing what a project says.

Options that lost for the archives:

- **The system's `tar`, and .NET through PowerShell for a `.zip`.** Each takes modes and links from the disk, and the two `tar`s and .NET each write another archive.
- **Modes and links from the unpacked runtime.** Right on macOS and Linux, and wrong on Windows.
- **Parsing `tar -tv`,** which GNU tar and bsdtar print each their own way, and whose columns can't be told apart in a name with spaces or an arrow.
- **A list of modes in the runtime.** An archive Fledge takes from elsewhere would have none.
- **The [minitar](https://github.com/halostatue/minitar) gem** to read the headers: at 1.2.1 it applies a GNU `L` record, but no `K`, and of a pax header only its `size`.

## Fledge in an app

An app built with `build-tools` runs `tools/fledge/fledge`, a launcher on the app's Ruby ([Launcher](launcher.md#a-program-that-runs-on-the-ruby-of-the-app-around-it)). `FledgeTool` gives that program a RubyGems home that holds the Fledge running the build and the gems it has activated, each with its compiled files in its `lib` and a specification with nothing left to build. The program adds the home to RubyGems' paths and activates Fledge, so the copy finds its gems as any Fledge does, and a build by the copy puts the copy in an app by the same code. The files go in before the app is signed, since they are code of the app's. The runtime's tools, which make apps and run no part of this one, stay out of every app: a build by the copy takes them from the runtime it downloads.

The Rust code in Fledge's gems has notices that no gem holds: Fledge's app build writes them (`tasks/extension_notices.rb`). So a Fledge with no `NOTICES.txt`, such as a checkout, is refused before anything compiles (ADR 111). Tests give `FledgeTool` a staged folder of Fledge (`test/support/fledge_folder.rb`), and no flag or variable gives a developer one.

The same folder has a manifest of each gem that the build compiled for the app, which `VendoredGems::Manifests` writes and the Fledge there reads ([Gems](gems.md#gems-of-the-app-that-fledge-is-in)).

`FledgeTool::OWN` lists what Fledge reads of its own folder when it runs, and a file Fledge comes to read outside it goes there too, or the copy fails where Fledge doesn't.

Options that lost:

- **One `lib` folder of every gem's files on the load path.** A build by the copy would have no specifications to copy the gems by, and each gem's license files would need another home.
- **A `Gemfile` for Fledge in `tools`.** [Launcher](launcher.md#a-program-that-runs-on-the-ruby-of-the-app-around-it) says why.

## Traps

- **A failed build leaves nothing.** `Assembly` removes the folder, the archive, and every installer of the same base name before it starts, and again when any step raises. An installer that [can't hold the app](#an-app-too-large-for-a-setup-program) is known beforehand and raises nothing there. Don't write output anywhere it doesn't know to remove.
- **The output folder may be inside the project.** `dist` usually is. `ProjectFiles` skips it by its `CACHEDIR.TAG`, and Assembly skips the output folder by path, so an app never contains itself.
- **Windows paths go to Windows tools as Windows paths.** NSIS's script and signtool's arguments take `Nsis.host_path`, with backslashes.
- **Windows' `tar.exe` reads its arguments in the ANSI code page,** so `Archive` runs it in the folder it unpacks into, with the archive on its standard input.
- **A new file the app must run needs its mode recorded.** Without it the archive gives it 0644, and `AssemblyTest` catches it only for what its app has.

## What this part doesn't do

- Give a console app an installer but a `.deb` and an `.rpm`, or a Linux app a signature.
- Change the runtime's files. An app is the runtime's files as released, less those that `RuntimeFolder` leaves behind, plus what the build adds beside them.
- Make an app update itself.
