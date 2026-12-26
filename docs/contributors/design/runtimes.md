# Runtimes

A runtime is the part of an app Fledge doesn't build per app: a relocatable CRuby with its standard library and default and bundled gems, Fledge's launchers, the tools a build needs on that platform, and the notices of everything in it. Fledge's CI builds one per platform from pinned inputs, and the release publishes what Fledge adds to Outfit's ruby in each, its kit; `fledge build` joins the kit with Outfit's archive (ADR 113). This document maps both halves: building runtimes in `tasks/`, and putting them together in `lib/`.

## Where fledge build finds a runtime

`Runtimes#archive(platform)` answers a path to the platform's runtime, an archive named `fledge-runtime-VERSION-PLATFORM.tar.gz` that it [joins](#the-kit-and-the-join) from two parts: the kit, `fledge-kit-VERSION-PLATFORM.tar.gz`, and the archive of Outfit's ruby that the kit was tested with. Both names are the ones this Fledge's version builds. The parts come from one of two sources:

1. **`FLEDGE_RUNTIME_DIR`,** when set (`Runtimes::Folder`), is the only place it looks. It holds each part under the name its release gives it. A kit there must match its SHA-256 unless `FLEDGE_RUNTIME_DIR_UNCHECKED` is set, and Outfit's archive must always match the kit, or the choice below. This is how a contributor builds apps on a runtime built locally.
2. **The release** (`Runtimes::Release`): the cache, `XDG_CACHE_HOME/fledge/runtimes` or `~/.cache/fledge/runtimes`, and for what it lacks or holds damaged, a download from `FLEDGE_RUNTIME_MIRROR/vVERSION` when set, or else the kit from Fledge's release and the archive from the URL the kit gives, through `Download.save`: locked against a second process downloading the same file, retried on transient failures, given up when it stalls, and kept only once its SHA-256 matches. Outfit's archive is cached in `outfit/SHA256/`, so a Fledge on the same ruby takes it from there.

`Runtimes::Joined` keeps each joined runtime under its name in a folder named for the kit's SHA-256, which stands for the pair, since a kit names the archive it was tested with, or for the kit and [the ruby that the project chose](#the-release-that-a-project-chose). Two builds can have different kits under one version, as CI's parallel tests and a contributor's rebuilds do, and with one path for a version each would replace the other's, which Windows refuses while a process has the file open. Beside the runtime is its SHA-256, so a damaged one is joined again, and a lock makes processes that want one runtime join it once. A joined archive's bytes can differ from CI's, since the compression library may, so nothing checks it against a published SHA-256; its parts are checked.

A platform's opt-in runtime (ADR 111) has a kit of its own, `fledge-kit-VERSION-PLATFORM-optin.tar.gz`, found the same way by a `Runtimes` made with `opt_in: true`, which never takes the default runtime in its place: the two hold different components, and an app's Ruby would behave otherwise than its developer chose.

A Fledge that has no SHA-256 for a kit refuses to download it. `Runtimes#at_hand` is the no-network form, for `--from`, which must not download.

`RuntimeContents.read` lists an archive with `tar` and reads its `rbconfig.rb` and `RUBY_DESCRIPTION` without unpacking it: the Ruby version and patch level, the arch, the gem folder and the gems it holds, its shared libraries, its RubyGems plugins, its executables, and its extension API folder. Gems, Linkage, and the CLI's Ruby check all read these instead of guessing.

### The release that a project chose

A project's [`ruby`](../../reference/fledge-kdl.md#ruby) node is a `RubyChoice`. `Runtimes` made with a `ChosenRuby` of it asks `Runtimes::ChosenRubies`, where it would ask `TestedRubies`, which archive a kit is joined with. The rest of a build doesn't know where a runtime's ruby came from unless it asks `Runtimes#choice`. That is `nil` when the project chose the release that the kit was tested with, so choosing it changes nothing.

- **The archive is found by what the kit's is for.** `ChosenRuby` takes the release's archive for the same use, such as `x86_64_linux_optin`, and the same line of Ruby. The names in `SHA256SUMS` say both, so a release that lacks either is refused before 25 MB are downloaded.
- **The runtime is checked before it is kept.** The join gives `ChosenRuby#check` the folder it laid the runtime out in. The check asks what CI would have asked of the kit's ruby: whether it needs a newer system than Fledge's apps (`OldestSystem`, which the pin watch asks of each release before it moves the pin), and, for a default runtime, whether Outfit rules all of it "both" (`DefaultContents`). A runtime in the cache has passed, so its folder is named for what it was checked for too: a project whose app needs a newer macOS can take a ruby that another project can't.
- **The check is given to `Runtimes`,** which doesn't load it, since the build of a runtime loads `runtimes.rb` in a Ruby with no gems.
- **This computer's Ruby is of the same release** when it compiles a gem for another platform, since the gem has to be compiled for the app's Ruby. `Runtimes#check_computer` asks whether the release has one before the compilers are downloaded.

## What a runtime holds

| Part | Where in the archive |
| - | - |
| Ruby, its standard library, default gems, and bundled gems | `bin`, `lib`, `include`, `libexec` (on Windows, under `ruby`) |
| the launchers | `launcher`, and on Windows `launcherw.exe` too |
| build tools | `tools`: on Windows NSIS and `llvm-readobj.exe`; in a Linux opt-in runtime, the AppImage runtime |
| Ruby's description | `RUBY_DESCRIPTION`, which the build reads and the app doesn't carry |
| notices | `notices`, with the sources of LGPL components, written by the [license audit](license-audit.md) |

`Assembly::RuntimeFolder` moves all of it into the app except the launchers (which it copies once per program), `tools`, `RUBY_DESCRIPTION`, and what only compiling gems needs: other libraries' headers, static libraries other than `libruby-static`, and `pkgconfig`.

## Where each platform's Ruby comes from

`runtime/sources.yml` pins every input by version and SHA-256, and lists the release of Outfit's ruby that each platform takes.

Every platform takes Outfit's ruby (ADR 110), from the release that `sources.yml`'s `outfit` pin lists, which the pin watch moves to each newer release ([Project tools](project-tools.md#a-pin-that-takes-a-releases-files-whole)): Outfit's default ruby for its default runtime, and its opt-in ruby for its opt-in runtime (ADR 111). `RuntimeBuilder::OutfitArchive` lays it out whole as [the join](#the-kit-and-the-join) does, and adds the RubyGems defaults. Each system's recipe then adds what else only Fledge uses: the launcher, compiled with the name of the ruby's shared libruby or DLL ([The launcher](launcher.md)), and a `bin/ruby` (on Windows, `ruby.exe` and `rubyw.exe`) of Fledge's in place of Outfit's, linked against that library. `OutfitLinux` adds AppImage's runtime, `OutfitMusl` is `OutfitLinux` with musl's hardening flags and a check that its programs load only musl's C library (`MuslRuntime`, where glibc's is `GlibcRuntime`), `OutfitDarwin` signs the two programs ad hoc, as every macOS runtime's are, and `Windows` adds NSIS and `llvm-readobj`. No recipe strips, prunes, or relocates any other file of Outfit's, since the license audit leaves Outfit's files to Outfit's only while they are as Outfit's SBOM lists them ([License audit](license-audit.md#outfits-ruby)). Each phone's runtimes, default and opt-in, take Outfit's ruby the same way, its AAR or XCFramework and files as released, and adds Fledge's own library: an AAR with the ruby program built with the NDK on Android, and its C as source on iOS ([Phone runtimes](phone-runtimes.md)). The parity check compares an app with Outfit's ruby as it comes, `bin/ruby` included ([Parity](parity.md)).

An object the recipes share unpacks the ruby, since they share nothing else: a Unix recipe compiles with the system's compiler and asks the ruby it unpacked for its library's name, and the Windows one cross-compiles with llvm-mingw and runs no file of the ruby. A Windows recipe that inherited from `RuntimeBuilder::Outfit` would inherit methods it can't use.

The rest of a runtime build is the same on every platform: compile the launchers with hardening flags and check the result has the protections its platform allows (`RuntimeBuilder::Hardening`); install `runtime/rubygems/operating_system.rb` as RubyGems' defaults, so the runtime looks for gems only in its gem folder; write `RUBY_DESCRIPTION`; run the license audit; and write the archive, [joined](#the-kit-and-the-join) of the runtime's kit and Outfit's archive.

`RuntimeBuilder::Key` records everything a build depends on (the pins, the launcher's sources, the build tasks, the toolchain's versions), and a build whose key matches the last one reuses its runtime, saying so; a mismatch names what changed.

A `RuntimeBuilder` made with `opt_in: true` builds a Linux, macOS, or Windows platform's opt-in runtime (ADR 111) the same way, whole, in a work folder of its own, so that the two runtimes of a platform build on one computer without taking each other's place. Its archive, SBOM, NOTICES, and source bundle carry `-optin` after the platform's name, and its notices send a recipient to its own source bundle.

CI builds the opt-in runtime of every platform right after its default one, in the same step, and the two travel in one artifact, `runtime-PLATFORM`, since `sources.yml` pins the inputs of both, and the plan decides once whether to build or reuse them; a release publishes both kits (`RuntimeBuilder.released`). `RuntimeComparison` (`tasks/runtime_comparison.rb`) reads the two archives of a platform in the run's `tmp/runtime`, built there or taken from the run that built them, and says whether they hold the same files outside `notices/`: by path, bytes, link target, and executable bit, with one difference that means nothing allowed, the order of `AvailableLibraries` in an XCFramework's `Info.plist`, which Xcode writes in no fixed order. The leg runs the parity check on the opt-in runtime only when they differ ([Parity](parity.md)).

## The gems a build reads compiled files with

A runtime is built where Ruby has no gems, and its license audit reads compiled files with `elftools`, which needs `bindata`, and `ruby-macho`. `ReaderGems` fetches the `.gem` file of each at the version and SHA-256 that `Gemfile.lock` gives, into the cache of the runtime's other downloads, unpacks it in a temporary folder, and puts it first on the load path. A Ruby that Bundler set up has them already. Nothing of them reaches a runtime or its license record.

They change no code in a runtime, but what they read of each file goes into its SBOM, so the [key](#where-each-platforms-ruby-comes-from) of a runtime covers their versions and SHA-256s, and so does the digest by which CI reuses a runtime (`StepInputs`). The rest of `Gemfile.lock` is in neither.

Options that lost:

- **A second reader, kept for a runtime's build and the license audit.** Two readers could judge one file differently, and each would be code to maintain.
- **`gem install` in the build's scripts.** It checks no SHA-256 that this repository lists.

## The kit and the join

`Fledge::RuntimeJoin` makes a runtime of Outfit's archive and a kit, and is the one place that knows how: Outfit's files go into the runtime's folder, or into `ruby/` in a Windows runtime; its `notices/` moves to `notices/outfit/`, which [the license audit](license-audit.md#outfits-ruby) names; and a file of the kit's replaces Outfit's at the same path. The kit is an archive of what Fledge adds to the ruby or changes in it, with `fledge-kit.json` at its top, which gives the URL and SHA-256 of the archive of Outfit's it was built on. The join refuses any other. It takes each mode and link from the two archives' headers, as [an app's archive](desktop-apps.md#archives) does, since a disk may keep neither, and less leave for anyone but a file's owner to write it: Outfit's Windows ruby says 0666 and 0777 in its headers. It renames the runtime into place only once it is whole.

A runtime's build writes the runtime through the join, so the archive CI tests is one the join made. It writes the kit beside the runtime, and puts Outfit's archive there too, so `tmp/runtime` holds both parts, as `FLEDGE_RUNTIME_DIR` takes them. A run uploads the kit with the runtime, which tests and tasks read by its name, and a release publishes the kit alone. `RuntimeBuilder::Kit` writes the kit after the audit, by comparing the folder the audit judged with Outfit's archive laid out again, so a recipe that adds or changes a file has no list to add it to. It fails when the folder lacks a file of Outfit's, which the join would put back.

### What the join fits to a ruby

The kit's programs run any ruby of one line of Ruby, since they load libruby by the line's name (`libruby.so.4.1`) and call only functions that every such ruby has. Two things in a kit are about one ruby: the folder that `operating_system.rb` is in, which has the name of that ruby's standard library (`4.1.0`, or `4.1.0+8` for a preview), and what the notices and the SBOM say of Outfit's release. `RuntimeJoin::Fitting` moves the file and rewrites both documents for the ruby it is given, by what the kit's `fledge-kit.json` says under `fit`.

A kit's own ruby goes through the same steps, and has to come out as the license audit wrote it: the build of a runtime fails when it doesn't. So every runtime that CI builds shows whether the audit still writes what the join looks for. When the join doesn't find what it is to rewrite, it fails and names the file, since a notice that gives another ruby's address would be wrong without a sign of it. The join also refuses a ruby that lacks a folder of source that the notices give.

Options that lost:

- **The RubyGems defaults in `site_ruby`,** whose path has no version, so that nothing would move. Every app's `$LOADED_FEATURES` would change for it.
- **The license audit in `lib/`,** to write both documents anew. Every developer would get the license map and the audit, to change a few lines.

## makensis for macOS and Linux

A build of a Windows app on macOS or Linux writes the app's setup program with `makensis`, which NSIS releases for Windows alone ([Desktop apps](desktop-apps.md#a-setup-program-written-on-macos-or-linux)). `RuntimeBuilder::Makensis` builds it from the source of the release that `sources.yml` pins, with SCons, NSIS's build tool, also pinned, and NSIS's default options. Another choice of options, such as longer strings, writes setup programs that the release's stubs misread.

A release publishes three, `fledge-makensis-VERSION-PLATFORM.tar.gz`, each with its notices: `arm64-darwin`, and `x86_64-linux-musl` and `aarch64-linux-musl`, which link everything statically and run on glibc's Linux too. `Runtimes#companion` finds one as it finds a kit, from the folder, the cache, the mirror, or the release, checked against `SHA256SUMS`.

It is no part of a runtime, and is built with the default runtime of its platform (`RuntimeBuilder#assets`), since that build runs where its compiler is, on a Mac and in Alpine. So CI needs neither another job nor another container for it, a run reuses it with the runtime it was built beside, and `RuntimeBuilder::Key` covers its inputs.

On Linux, `makensis_iconv.c` stands before musl's `iconv_open`. makensis asks for `CP1252//TRANSLIT`, whose suffix is GNU's, and musl refuses the name, so makensis stops as it starts. The linker's `--wrap` puts the function there and leaves NSIS's source as released.

The options weighed, against "nothing that the developer installs", ADR 113's driver that Fledge releases by itself, and what each costs a developer who never builds for Windows. For what was chosen, that developer downloads nothing. One who builds for Windows downloads less than 1 MB with each version of Fledge.

Options that lost:

- **In every Windows runtime's kit,** beside `makensis.exe`. A folder or a mirror would hold one file less, but a Windows leg would wait for the Mac's and both Linux legs, and nobody could build a Windows runtime on one computer. Every developer on Windows would download three programs that can't run there.
- **In the runtimes of macOS and Linux.** Every developer there would download it, whether or not they build for Windows, and `--target` doesn't take the runtime of the computer that builds.
- **One release of it apart from Fledge's,** pinned by SHA-256 in `lib/` as rcodesign is. The file would download once for many versions. A person, or another workflow that pushes to `trunk`, would publish it and then commit its SHA-256 at each move of NSIS, which ADR 113 took out of Fledge's own releases.
- **Homebrew's, Debian's, or electron-builder's build.** None is for every computer, and Debian's and electron-builder's write other bytes ([#599](https://github.com/setdef/Fledge/issues/599)).
- **Compiling it on the developer's computer,** which needs a C++ compiler, Python, and zlib's headers there.
- **GNU libiconv in place of `makensis_iconv.c`.** It is under the LGPL, whose duties the release would take on for one name.
- **A program for each C library on Linux.** Two builds and two files for what one program does.
- **Compiling the files with a list of Fledge's,** without SCons. The list and NSIS's default options would be copies to keep, and the pin watch moves NSIS with nobody reading its build.

## Where AppImage's runtime comes from

A Linux opt-in runtime's `tools/appimage-runtime` is AppImage's type 2 runtime. A default Linux runtime has neither it nor the sources that came with it, since it links libfuse, under the LGPL-2.1, which Outfit rules opt-in only (ADR 111). `licenses.yml` marks the program and each library linked into it `optin_only`, so the audit fails a default runtime that holds one. `LinuxRuntime` copies the program into the opt-in runtime alone, and `linux-runtime.sh` starts Alpine only to build that runtime. `RuntimeBuilder::AppImageRuntime` builds the program from the source of the release `sources.yml` pins, as AppImage's scripts build it but for their patch to libfuse (`RuntimeBuilder::AppImageRuntime` says why), with each library it links taken from a pin. Each of AppImage's builds links the versions its scripts list and the packages Alpine served on the day it ran, so a fix to one of those libraries reached an app only after AppImage built again. Fledge's build links the fix once the library's pin moves.

It links musl statically, so it builds in Alpine. The glibc image has no musl, so `.github/scripts/linux-runtime.sh` builds it in an Alpine image before it enters the glibc image, and names the file in `FLEDGE_APPIMAGE_RUNTIME`; the glibc build stops when no such file exists. The program is the glibc platform's, which Alpine's computer isn't, so that build is told its platform by name (`RuntimeBuilder.appimage_runtime_builder`) and never asks the computer for it.

### Reusing the program

Installing Alpine's packages takes minutes and linking the program takes seconds, so the script decides on the computer, before it starts any container, whether the program has to be built. `ruby tasks/runtime_builder.rb appimage-runtime-check` reads the record beside the program (`tmp/appimage-runtime/runtime-ARCHITECTURE.key.json`) through `RuntimeBuilder::Key`, as a runtime's build reads its own, and exits 0, saying the program is reused, or exits 1, saying which inputs changed. The script starts Alpine only after an exit of 1, so a rebuild of the opt-in runtime starts no Alpine container when its inputs are the ones the record describes.

The record holds a digest for each input, and the program's SHA-256:

| Input | What the record reads |
| - | - |
| source pins | the pins of AppImage's source, zlib, libfuse, and squashfuse |
| Alpine image | the image's digest |
| Alpine packages | the versions `alpine-packages` pins |
| recipe | `appimage_runtime.rb`, `alpine-packages.sh`, and `linux-runtime.sh`, which chooses the image, its environment, and its command (more than the program needs, and a needless build is the safe error) |
| build | the architecture |

No other pin is an input, so a move of Ruby's pin leaves the program as it is. A build removes the program and its record first and writes the record last, by renaming a file of its own into place, so a build that fails or is stopped has no record, and the SHA-256 shows a program cut short or changed afterwards to be another than the one built.

The record can't see what Alpine installs beyond the pins, since that is known only after `apk add` runs in the container. `alpine-packages.sh` installs `NAME~UPSTREAM`, which any build (`-rN`) of the pinned upstream version satisfies, and the pin watch compares upstream versions, so a rebuild of a pinned package leaves every pin as it was. The 13 pinned packages also pull in others, which follow Alpine's branch: an install on x86_64 left 71 packages in the image, among them `fortify-headers` and `libgcc-static`. A computer that keeps its checkout therefore keeps a program built before such a rebuild until an input changes or `tmp/appimage-runtime` is deleted. It is accepted because no workflow saves or uploads `tmp/appimage-runtime`, so each CI build starts from no program and links what Alpine serves that day, and because an exact install (`NAME=VERSION`) would fail the build whenever Alpine rebuilds a package, while still leaving the dependencies open.

## The floor of a Linux runtime

`Platform::LINUX_FLOORS` is the one list of the oldest glibc each Linux runtime runs on: 2.39 for ARM64's default runtime, and 2.28 for the three others, as Outfit's rubies have it. A `LinuxFloor` holds what follows from a glibc: the libstdc++ every Linux with it has, and a distribution to build on.

A runtime builds in the manylinux image of its floor's glibc, which `sources.yml`'s `manylinux` pin lists by that glibc (`RuntimeBuilder#glibc_image`). The image matters twice. What is compiled there doesn't need a newer glibc. And each program the linker makes contains that glibc's start code, `sysdeps/aarch64/start.S` on ARM64, which is under the LGPL: from glibc 2.37 with an exception for linking, and before without one (read in glibc's source at its tags for 2.28, 2.36, 2.37, and 2.39). x86-64's has the exception in 2.28 already. So a default runtime's launcher and `bin/ruby` for ARM64 can't come from manylinux_2_28 (ADR 111), and 2.39 is the oldest glibc after 2.36 that PyPA maintains an image for. The opt-in runtime's programs do contain the 2.28 code, so its notices list it, with the source of glibc and of those programs, which let a recipient link them again ([License audit](license-audit.md#glibcs-start-code-on-arm64-linux)).

Options that lost:

- **One floor, 2.39, for both of ARM64's runtimes.** Nobody could ship an app to an older ARM64 system, where Outfit's opt-in ruby and the LGPL both allow it.
- **One floor, 2.28, with the start code in every runtime.** A default app would contain code that Outfit rules "opt-in only".
- **A floor read from the runtime when an app is built.** The warnings and the documents need it before a runtime is downloaded, and the build of a runtime would then have nothing to hold its files to.

## The floor of a musl runtime

`Platform::MUSL_MINIMUM` is the oldest musl every runtime for Linux with musl runs on, 1.2.5, on both processors. Outfit's rubies set it: their `libruby` takes `statx`, which musl gained in 1.2.5, and Fledge supports the systems that Outfit's rubies support ([#569](https://github.com/setdef/Fledge/issues/569)), so it doesn't build Ruby to run on an older musl.

musl's symbols have no versions, so no file says which musl it needs. `OldestSystem` compares instead: each symbol that an ELF file of a ruby takes, and binds other than weakly, has to be defined by a file of the ruby or by the C library of that musl, whose symbols `lib/fledge/musl-RELEASE.symbols` lists. The build of a runtime (`MuslRuntime`), the pin watch, and the check of [a project's chosen ruby](#the-release-that-a-project-chose) all ask it. A ruby that came to need a system library beside musl's would fail too, and the message would call for a newer musl.

Options that lost:

- **A list of the functions each release of musl gained.** It can't name those of a release made after the list was written, which is the one a new ruby would need.
- **Starting each runtime in an Alpine of that musl.** The pin watch runs on x86-64, so ARM64's rubies would need emulation, and a start loads only the files it requires.

## Running the images

`.github/scripts/linux-runtime.sh` runs two images, each pinned by digest: Alpine's, which builds AppImage's runtime and the whole of a musl runtime, and the manylinux image of the runtime's floor, which builds the rest of a glibc runtime. The manylinux image of a default runtime's floor also builds Fledge as an app on that runtime ([Fledge as an app](project-tools.md#fledge-as-an-app)), which needs `docker` or `podman`. A runtime's build runs the images with the first of these the computer has:

1. **`docker`,** as CI's runners have it. Docker's root is the computer's root, so each container ends by giving what it wrote in the checkout and the download cache to the account that ran the script (`FLEDGE_OWNER`, `.github/scripts/hand-back.sh`).
2. **Rootless `podman`.** Its root is that account, so what a container's root wrote is the account's already, and `FLEDGE_OWNER` would give it away to another user's ID. A file that another user of the container wrote, such as apt's `_apt`, is a subordinate ID's on the computer, which the account can neither write nor remove, so `hand-back.sh` gives it to the container's root. A `docker` command that is rootless Podman's (podman-docker) is run the same way. Podman stops on an image named without a registry unless the computer lists registries, so the script gives Alpine's image its registry.
3. **crane and bubblewrap,** for a computer with neither: crane unpacks the image, and bubblewrap enters it as root of a user namespace, which maps the account to root and no other user.

Podman comes before bubblewrap because bubblewrap can't run Alpine's package scripts where AppArmor confines its children. On Ubuntu 26.04.1 (kernel 7.0, bubblewrap 0.11.1, `kernel.apparmor_restrict_unprivileged_userns` set to 1), `apk add` stops at the busybox trigger with `execve: Permission denied`. A trace of the run shows apk-tools 3.0.9, which Alpine 3.24 ships, writing the trigger to a memory file (`memfd_create` with `MFD_EXEC`) and running it by `execve("/proc/self/fd/7")`, which fails with `EACCES`. Inside bubblewrap, `/proc/self/attr/current` reads `bwrap//&unpriv_bwrap`, the profile that Ubuntu's `bwrap-userns-restrict` gives bubblewrap's children, and that profile's rule for executing a file matches a path (`allow pix /**`), which a memory file lacks. A trial without Alpine shows the confinement and not apk is the cause: a script in a memory file runs outside bubblewrap on that computer and fails inside it with `EACCES`, while a script file runs inside it. No kernel log was readable, so the profile is the cause by that evidence and not by a denial message. The same `apk add` succeeds in bubblewrap on Ubuntu 24.04 under WSL2, and in rootless Podman 5.7.0 on the Ubuntu 26.04 computer.

Options weighed, against CONTRIBUTING's rules (no root, pinned inputs, images by digest) and the aim that a contributor's build proves what CI's build makes:

- **Podman where `docker` is absent** was chosen. It runs the pinned image as Docker does, scripts included, through an OCI runtime instead of a hand-made unpacking, without root.
- **Bubblewrap with `apk add --no-scripts`** lost. It installs the same paths, types, links, and modes as the default install (compared on Ubuntu 24.04 under WSL2, with the files' contents not compared), and its `apk add` succeeds on the Ubuntu 26.04 computer. It loses because a contributor's build would skip scripts that CI's build runs, those of packages added by a later pin move included, and nothing would show the difference. Podman runs every script.
- **Changing AppArmor's policy** lost: it needs root on the contributor's computer.

A musl runtime builds in the same Alpine image as AppImage's runtime, `images.alpine-ruby`, with the packages `alpine-packages.sh runtime` installs, and the image's Ruby runs the builder, so the script downloads no Ruby for it as it does `manylinux-ruby` for the manylinux image. Its opt-in runtime takes AppImage's runtime from the same step as a glibc one, named for the glibc platform of its architecture, since the program links musl statically and is the same for both: on a CI leg that builds both, the glibc build makes it and the musl build reuses it.

Installing those packages takes as long as the build itself: on an x86_64 Linux computer on 2026-12-18, a build of x86_64-linux-musl's default runtime took 19 seconds, and a reuse of it in Alpine 16, nearly all of it installing 43 packages. So the script decides on the computer, before Alpine starts, whether the runtime has to be built, as it does for AppImage's runtime ([Reusing the program](#reusing-the-program)): `ruby tasks/runtime_builder.rb runtime-check` reads the runtime's record as its build would, but for the toolchain, since the compiler is known only once the packages are installed, and the image and the packages' versions are pins already. A rebuild Alpine makes of a pinned package's version goes unseen, as it does for AppImage's runtime. A glibc runtime has no such check: its image has its compiler, so the build there judges the runtime in seconds.

Options that lost:

- **A bare Alpine image, and a Ruby downloaded into it,** as the manylinux image takes `manylinux-ruby`. It needs another pin, for a musl Ruby, to run the same builder the Alpine image's Ruby runs.
- **Building on the glibc runner with a musl cross-compiler.** Each platform's runtime builds on a computer of that platform ([Fledge's architecture](architecture.md#what-the-design-answers-to)), and the launcher's `-fanalyzer` run and the license audit read what Alpine's own GCC and binutils make.

The runner doesn't change what a runtime holds: one commit's default x86_64 glibc runtime, built through Podman on Ubuntu 26.04 and through bubblewrap on Ubuntu 24.04 under WSL2, has the same contents in 3143 of its 3144 files, and the one that differs is `notices/sbom.spdx.json`.

A computer with neither Docker nor Podman, where AppArmor confines bubblewrap's children as above, still stops at apk's trigger.

The checks of apps built on a musl runtime run in the same image, through `.github/scripts/run-alpine-checks.sh`, which ci.yml's step and `rake runtime:prove` both call, so that the container's command is written once. A computer whose C library is glibc's can't run a musl runtime's apps, so the proof of a musl platform builds both of its runtimes and runs every test and the parity check in Alpine, as CI does, and leaves out the built-app tests and the parity check that run apps on this computer. The script chooses `docker`, or else `podman`, as `linux-runtime.sh` does, from a copy of its own, since a change to `linux-runtime.sh` builds every Linux runtime again (`StepInputs::RUNTIME`).

## The tasks

| Task | What it does |
| - | - |
| `rake runtime[PLATFORM]` | builds this computer's runtime, or PLATFORM's (such as `android` or `aarch64-mingw-ucrt` on a Mac or Linux), into `tmp/runtime`, and for a Mac's or musl Linux's, [makensis](#makensis-for-macos-and-linux) |
| `rake runtime[PLATFORM,optin]` | builds PLATFORM's opt-in runtime into `tmp/runtime` |
| `rake runtime:prove[PLATFORM]` | builds the default and opt-in runtimes and runs CI's checks of apps built from them; for a musl platform, the checks run in Alpine |

## Traps

- **A runtime builds only on the platform it is for,** except Android's, and a Windows runtime, which builds on any computer llvm-mingw has a release for that also has zstd or 7-Zip's `7zz`, since its build runs nothing of Windows'. CI builds each Windows runtime on its own Windows leg all the same, where the tests of its apps run.
- **A Linux runtime's glibc floor depends on the platform and on which runtime it is** ([The floor of a Linux runtime](#the-floor-of-a-linux-runtime)). The build fails, naming the files, when a file of the runtime needs a newer glibc than its floor, since every app built on that runtime would inherit the need.
- **A runtime holds no version of Fledge's.** Its file names hold the version of the release that publishes it, and nothing in it does: its notices and SBOM list the commit that built it, its top folder and its source bundle's folder are named for the platform alone, and the iOS framework's bundle version is Ruby's. So one runtime ships unchanged in every release whose runtime files are the ones it was built from: a run that takes it from an earlier run names its files for its own version (`RuntimeBuilder#name_assets`), and a version commit's run takes every runtime from its parent's run (`tasks/ci_plan.rb`). A build in a container is given the commit as `FLEDGE_COMMIT` (`LicenseAudit.commit`).
- **Pins move together.** A Ruby pin appears in several places; `runtime/upstreams.yml` says which pins each upstream moves, and [Project tools](project-tools.md) moves them.

## What this part doesn't do

- Build a runtime during `fledge build`. Developers never compile Ruby.
- Use the developer's Ruby, or a Ruby on the computer the app runs on.
- Change a released runtime. A fix is a new release.
