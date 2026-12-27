# Install Fledge

In this guide, you install `fledge` on your computer, with a package manager or from a release's archive. The guide also says how to upgrade it, remove it, and change from one way of installing it to another. Each way installs the same app, which is built with Fledge itself: `fledge`, the Ruby it runs on, and Fledge's gems, in one folder. You don't need Ruby, Bundler, or a compiler to install it or to run it, and each way leaves the `ruby`, `gem`, and `bundle` that your shell finds as they are.

Fledge is installed only as this app. A project that keeps Fledge in its `Gemfile` moves to it, as [Move a project from the gem](#move-a-project-from-the-gem) says.

## Choose how to install it

| Install it with | On | When |
| - | - | - |
| [Homebrew](#install-it-with-homebrew) | macOS 26 or later on Apple silicon, or Linux on x86-64 with glibc 2.28 or later | you install your other tools with Homebrew |
| [Scoop](#install-it-with-scoop) | Windows 11 on x64 | you install your other tools with Scoop |
| [mise](#install-it-with-mise) | every computer in [the table of archives](#pick-the-archive-for-your-computer) | everyone who works on a project, and its CI, should build with one version of Fledge |
| [The archive](#install-it-from-the-archive) | every computer in that table | you use none of these package managers |

Homebrew and Scoop install the newest release. For another one, use mise or the archive. Fledge has no app for an Intel Mac.

## Install it with Homebrew

With [Homebrew](https://brew.sh) installed, run:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```sh
brew install setdef/tap/fledge
```
<!-- SPDX-SnippetEnd -->

`fledge --version` then prints `fledge` and the version.

The full name tells Homebrew which repository has Fledge's formula, and that you trust it. The short name doesn't, so `brew install` stops:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```sh
# Wrong: Homebrew finds no fledge, or refuses to load it "from untrusted tap setdef/tap".
brew install fledge
```
<!-- SPDX-SnippetEnd -->

## Install it with Scoop

With [Scoop](https://scoop.sh) installed, add setdef's bucket once, and install `fledge` from it:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```powershell
scoop bucket add setdef https://github.com/setdef/scoop-bucket
scoop install fledge
```
<!-- SPDX-SnippetEnd -->

`fledge --version` then prints `fledge` and the version. When `scoop bucket add` stops with `Git is required for buckets`, run `scoop install git`, and then both commands again.

## Install it with mise

[mise](https://mise.jdx.dev)'s github backend installs `fledge` from Fledge's releases, and puts it on your `PATH`. Put this in a project's `mise.toml`, or in `~/.config/mise/config.toml` for every project, and run `mise install`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```toml
[tools]
"github:setdef/Fledge" = { version = "latest", strip_components = 1, bin_path = "." }
```
<!-- SPDX-SnippetEnd -->

`mise exec -- fledge --version` then prints the version it installed. The line is the same on every platform in [the table of archives](#pick-the-archive-for-your-computer): mise picks the archive for your system and processor, and for musl on a Linux that has it. With `strip_components` and `bin_path`, mise puts the `fledge` program on your `PATH`, and leaves the app's Ruby off it.

mise's github backend applies a default `minimum_release_age` of 24 hours when it resolves `latest`, so `version = "latest"` installs the newest release that is at least a day old. To install a newer release, write its number in place of `latest`, as in `version = "X.Y.Z"`: mise doesn't hold back an exact version. A project that pins the version builds with the same Fledge, and the same runtimes, on every computer.

Fledge has no app for an Intel Mac. `mise install` succeeds there, but mise installs an archive for Windows, and `fledge` isn't found. In a project whose developers have both kinds of Mac, add `os` to the line, so that mise skips Fledge on an Intel Mac and installs the project's other tools:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```toml
[tools]
"github:setdef/Fledge" = { version = "latest", strip_components = 1, bin_path = ".", os = ["linux", "macos/arm64", "windows"] }
```
<!-- SPDX-SnippetEnd -->

## Install it from the archive

Each release has an archive of `fledge` for every desktop platform. Download the one for your computer, check it, unpack it, and put it on your `PATH`.

### Pick the archive for your computer

| Your computer | Archive |
| - | - |
| Linux on x86-64, with glibc 2.28 or later | `fledge-x86_64-linux.tar.gz` |
| Linux on ARM64, with glibc 2.39 or later | `fledge-aarch64-linux.tar.gz` |
| Linux on x86-64, with musl 1.2.5 or later, as Alpine 3.20 has | `fledge-x86_64-linux-musl.tar.gz` |
| Linux on ARM64, with musl 1.2.5 or later | `fledge-aarch64-linux-musl.tar.gz` |
| macOS 26 or later, on Apple silicon | `fledge-arm64-darwin.tar.gz` |
| Windows 11 on x64 | `fledge-x64-mingw-ucrt.zip` |
| Windows 11 on ARM64 | `fledge-aarch64-mingw-ucrt.zip` |

A release lists the archives under **Assets**, beside `SHA256SUMS`, which holds each file's SHA-256 checksum. Releases before 0.30.3 have no archive of `fledge`. A `fledge` downloads the runtimes of the release it came from, so the apps it builds carry that release's Ruby. The commands in this section download the newest release; for another, replace `latest/download` in each address with `download/` and the release's tag.

### On Linux or macOS

Download the archive and `SHA256SUMS`, here for macOS:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```sh
curl -fLO https://github.com/setdef/Fledge/releases/latest/download/fledge-arm64-darwin.tar.gz
curl -fLO https://github.com/setdef/Fledge/releases/latest/download/SHA256SUMS
```
<!-- SPDX-SnippetEnd -->

Check the archive against `SHA256SUMS`. On macOS, run `shasum`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```sh
shasum -a 256 --check --ignore-missing SHA256SUMS
```
<!-- SPDX-SnippetEnd -->

It prints a line for the archive:

```text
fledge-arm64-darwin.tar.gz: OK
```

`--ignore-missing` skips the files of the release that you didn't download.

On Linux, check the archive's line of `SHA256SUMS` with `sha256sum`, with the name of the archive you downloaded in place of `fledge-x86_64-linux.tar.gz`. The command works with GNU's `sha256sum` and with BusyBox's, which Alpine has:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```sh
grep '  fledge-x86_64-linux.tar.gz$' SHA256SUMS | sha256sum -c
```
<!-- SPDX-SnippetEnd -->

It prints `fledge-x86_64-linux.tar.gz: OK`.

On either system, when the line says `FAILED`, or `sha256sum` or `shasum` says it found no line or file to check, the command exits with 1, and the archive isn't the one the release published, or `SHA256SUMS` doesn't list it: delete it, and run nothing from it.

Unpack the archive, and run `fledge` from the folder it makes:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```sh
tar -xzf fledge-arm64-darwin.tar.gz
./fledge-arm64-darwin/fledge --version
```
<!-- SPDX-SnippetEnd -->

It prints `fledge` and the version of the release you downloaded.

> [!WARNING]
> **On macOS, a download from a web browser doesn't run.** Safari, Chrome, and other browsers mark what they download as from the internet, `tar` passes the mark on to each file it unpacks, and macOS then ends `fledge` before it prints anything, with exit status 137. `curl` marks nothing. Once the archive has passed the check, remove the mark from the folder:
>
> <!-- SPDX-SnippetBegin -->
> <!--
>   SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
>   SPDX-License-Identifier: MIT-0
> -->
> ```sh
> xattr -dr com.apple.quarantine fledge-arm64-darwin
> ```
> <!-- SPDX-SnippetEnd -->

### On Windows

In PowerShell, download the archive and `SHA256SUMS`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```powershell
Invoke-WebRequest https://github.com/setdef/Fledge/releases/latest/download/fledge-x64-mingw-ucrt.zip -OutFile fledge-x64-mingw-ucrt.zip
Invoke-WebRequest https://github.com/setdef/Fledge/releases/latest/download/SHA256SUMS -OutFile SHA256SUMS
```
<!-- SPDX-SnippetEnd -->

Check the archive against its line in `SHA256SUMS`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```powershell
$line = Select-String -Path SHA256SUMS -SimpleMatch -Pattern '  fledge-x64-mingw-ucrt.zip'
(Get-FileHash fledge-x64-mingw-ucrt.zip).Hash -eq $line.Line.Split(' ')[0]
```
<!-- SPDX-SnippetEnd -->

It prints `True`. When it prints `False`, the archive isn't the one the release published: delete it, and run nothing from it.

Unpack the archive, and run `fledge.exe` from the folder it makes:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```powershell
Expand-Archive fledge-x64-mingw-ucrt.zip -DestinationPath .
.\fledge-x64-mingw-ucrt\fledge.exe --version
```
<!-- SPDX-SnippetEnd -->

### Run it by its name

Keep the folder whole, and put `fledge` on your `PATH`, so that your shell finds it in any project's folder: link it into a folder on `PATH` on Linux or macOS, or put its folder on `PATH` on Windows, as [Install a console app by hand](install-a-console-app.md) shows for any app Fledge builds. For the shell you are in, on Linux or macOS:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```sh
export PATH="$PWD/fledge-arm64-darwin:$PATH"
```
<!-- SPDX-SnippetEnd -->

> [!WARNING]
> **The folder's `bin` holds the app's Ruby, not `fledge`.** Put the folder, or a link to its `fledge`, on your `PATH`, never its `bin`: that would put the app's `ruby`, `gem`, and `bundle` ahead of the ones you use. And `fledge` copied out of its folder doesn't run: it starts the Ruby beside it, and stops with `this app is incomplete` when it isn't there.

## Upgrade or remove it

| Installed with | Upgrade it | Remove it |
| - | - | - |
| Homebrew | `brew upgrade fledge` | `brew uninstall fledge` |
| Scoop | `scoop update fledge` | `scoop uninstall fledge` |
| mise | `mise upgrade`, or, for an exact `version`, write the newer one and run `mise install` | `mise unuse github:setdef/Fledge` in the project's folder, or `mise unuse --global github:setdef/Fledge` for the line in `~/.config/mise/config.toml` |
| the archive | put the newer release's folder in place of the old one, as [Update the app](install-a-console-app.md#update-the-app) shows, after you check its archive | delete the folder, and take it off your `PATH`, as [Remove the app](install-a-console-app.md#remove-the-app) shows |

After an upgrade, build your apps again: an app keeps the runtime it was built with. [The changelog](../../CHANGELOG.md) lists what changed in each release, and marks each breaking change.

Homebrew and Scoop don't look for newer releases each time you run them. To have the newest at once, run `brew update` or `scoop update` first. Scoop keeps the older version's folder until you run `scoop cleanup fledge`, and the archives it downloaded until you run `scoop cache rm fledge`.

`fledge` keeps the runtimes and gems it downloads in `~/.cache/fledge`, or, when `XDG_CACHE_HOME` is set, in the `fledge` folder there. No package manager deletes that folder: once you have removed `fledge`, delete it too.

## Change how you installed it

With `fledge` installed two ways, your shell runs the one that comes first on your `PATH`, and you may upgrade the other. So remove the one you have before you install the next:

1. Remove it, as [the table](#upgrade-or-remove-it) says for the way you installed it. Keep `~/.cache/fledge`, which the next one uses.
2. Install it the other way.
3. Open a new terminal, and list each `fledge` that your shell finds. On Linux or macOS:

   <!-- SPDX-SnippetBegin -->
   <!--
     SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
     SPDX-License-Identifier: MIT-0
   -->
   ```sh
   type -a fledge
   ```
   <!-- SPDX-SnippetEnd -->

   In PowerShell:

   <!-- SPDX-SnippetBegin -->
   <!--
     SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
     SPDX-License-Identifier: MIT-0
   -->
   ```powershell
   Get-Command fledge -All
   ```
   <!-- SPDX-SnippetEnd -->

   The list has one line for `fledge`. If it has more, each path shows how that one was installed, such as `scoop\shims\fledge.exe`, or the folder you unpacked an archive into: remove the ones you don't want.

If a project's `mise.toml` lists Fledge, leave the line there for the others who work on it: mise runs that version in the project's folder, and your other `fledge` runs everywhere else.

## Move a project from the gem

Earlier releases of Fledge were also a gem, which a project kept in its `Gemfile` as `gem "fledge", github: "setdef/Fledge", tag: "vX.Y.Z"`. That is no longer a way to install Fledge, so a project that has the line moves to the app:

1. Install the app of the release in the line's `tag`, or a newer one. The first release with an app is 0.30.3, so a project on an older tag moves to a newer release at the same time. To pin it for everyone who works on the project, put the release's number in `version` in the line in [Install it with mise](#install-it-with-mise), in the project's `mise.toml`.
2. Take the `fledge` line out of the project's `Gemfile`, and lock the project again, so that `Gemfile.lock` holds only your program's gems. fledge refuses a lockfile the `Gemfile` has moved past.

   <!-- SPDX-SnippetBegin -->
   <!--
     SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
     SPDX-License-Identifier: MIT-0
   -->
   ```sh
   fledge bundle lock
   ```
   <!-- SPDX-SnippetEnd -->

   A project that kept Fledge in a separate `Gemfile`, such as `build/Gemfile`, to keep it out of the app, deletes that file and its `Gemfile.lock`.
3. Run `fledge build` where you ran `bundle exec fledge build`, in scripts and CI jobs too: the app is no part of the project's bundle.

The app then holds only the gems your program's `Gemfile.lock` locks, with none of Fledge's, and no longer pins your program's `bigdecimal` and `base64` to the older versions that Fledge's KDL reader needed.

## Next

[The tutorial](../tutorial.md) builds a two-line program into an app with the `fledge` you installed.
