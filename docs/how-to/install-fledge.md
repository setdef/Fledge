# Install Fledge

In this guide, you download `fledge` from a release of Fledge, check the download, and run it. Each release has an archive of `fledge` for every desktop platform, built with Fledge itself: the archive holds `fledge`, the Ruby it runs on, and Fledge's gems, in one folder. You need no Ruby, Bundler, or compiler to install it or to run it.

Fledge is installed only as this app. A project that keeps Fledge in its `Gemfile` moves to it, as [Move a project from the gem](#move-a-project-from-the-gem) says.

## Pick the archive for your computer

| Your computer | Archive |
| - | - |
| Linux on x86-64, with glibc 2.28 or later | `fledge-x86_64-linux.tar.gz` |
| Linux on ARM64, with glibc 2.39 or later | `fledge-aarch64-linux.tar.gz` |
| Linux on x86-64, with musl, as Alpine has | `fledge-x86_64-linux-musl.tar.gz` |
| Linux on ARM64, with musl | `fledge-aarch64-linux-musl.tar.gz` |
| macOS 26 or later, on Apple silicon | `fledge-arm64-darwin.tar.gz` |
| Windows 11 on x64 | `fledge-x64-mingw-ucrt.zip` |
| Windows 11 on ARM64 | `fledge-aarch64-mingw-ucrt.zip` |

A release lists the archives under **Assets**, beside `SHA256SUMS`, which holds each file's SHA-256 checksum. Earlier releases have no archive of `fledge`. A `fledge` downloads the runtimes of the release it came from, so the apps it builds carry that release's Ruby. The commands in this guide download the newest release; for another, replace `latest/download` in each address with `download/` and the release's tag.

## On Linux or macOS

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

On Linux, check the archive's own line of `SHA256SUMS` with `sha256sum`, with the name of the archive you downloaded in place of `fledge-x86_64-linux.tar.gz`. The command works with GNU's `sha256sum` and with BusyBox's, which Alpine has:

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

## On Windows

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

## Run it by its name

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

## Install it with mise

[mise](https://mise.jdx.dev)'s github backend installs `fledge` from Fledge's releases, and puts it on your `PATH`. Put this in a project's `mise.toml`, or in `~/.config/mise/config.toml` for every project, and run `mise install`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```toml
[tools."github:setdef/Fledge"]
version = "latest"
strip_components = 1
bin_path = "."

[tools."github:setdef/Fledge".platforms]
macos-arm64 = { asset_pattern = "fledge-arm64-darwin.tar.gz" }
linux-x64 = { asset_pattern = "fledge-x86_64-linux.tar.gz" }
linux-arm64 = { asset_pattern = "fledge-aarch64-linux.tar.gz" }
windows-x64 = { asset_pattern = "fledge-x64-mingw-ucrt.zip" }
windows-arm64 = { asset_pattern = "fledge-aarch64-mingw-ucrt.zip" }
```
<!-- SPDX-SnippetEnd -->

`mise exec -- fledge --version` then prints the version it installed. With `strip_components` and `bin_path`, mise puts the `fledge` program on your `PATH`, and leaves the app's Ruby off it.

mise's github backend applies a default `minimum_release_age` of 24 hours when it resolves `latest`, so `version = "latest"` installs the newest release that is at least a day old. To install a newer release, write its number in place of `latest`, as in `version = "X.Y.Z"`: mise doesn't hold back an exact version. A project that pins the version builds with the same Fledge, and the same runtimes, on every computer.

On Linux with musl, the recipe installs the glibc build, since the `platforms` table of mise's github backend has a key for an operating system and a CPU architecture only, and mise ignores its `libc` option when `asset_pattern` is set. Use these lines in that table instead:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```toml
[tools."github:setdef/Fledge".platforms]
linux-x64 = { asset_pattern = "fledge-x86_64-linux-musl.tar.gz" }
linux-arm64 = { asset_pattern = "fledge-aarch64-linux-musl.tar.gz" }
```
<!-- SPDX-SnippetEnd -->

## Move a project from the gem

Earlier releases of Fledge were also a gem, which a project kept in its `Gemfile` as `gem "fledge", github: "setdef/Fledge", tag: "vX.Y.Z"`. That is no longer a way to install Fledge, so a project that has the line moves to the app:

1. Install the app of the release the line's tag names, or a newer one. The first release with an app is 0.30.3, so a project on an older tag moves to a newer release at the same time. To pin it for everyone who works on the project, put the release's number in `version` in the recipe in [Install it with mise](#install-it-with-mise), in the project's `mise.toml`.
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

## Upgrade or remove it

To upgrade, download the newer release's archive, check it, and put its folder in place of the old one, as [Update the app](install-a-console-app.md#update-the-app) shows. With mise, change `version`, or run `mise upgrade`. Then build your apps again: an app keeps the runtime it was built with. [The changelog](../../CHANGELOG.md) lists what changed in each release, and marks each breaking change.

To remove `fledge`, delete its folder, and take it off your `PATH`. `fledge` keeps the runtimes and gems it downloads in `~/.cache/fledge`, or `fledge` in the folder `XDG_CACHE_HOME` names: delete that folder too.

## Next

[The tutorial](../tutorial.md) builds a two-line program into an app with the `fledge` you installed.
