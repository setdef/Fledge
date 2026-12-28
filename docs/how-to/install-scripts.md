# Let people install your app with one line

`fledge build` can write two scripts that install a console app from its releases on GitHub: `install.sh`, for macOS and Linux, and `install.ps1`, for Windows. You upload them with each release, and put one line for each system on your website. A person who runs the line gets the newest release for their computer, and running it again upgrades the app.

This guide does that for `alibi`, a console app whose releases are in the GitHub repository `example/alibi`. A windowed app comes with [installers](windowed-app.md) instead.

## Ask for the scripts

In `fledge.kdl`, say where the repository is, and list every platform that you publish the app for:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
name "alibi"
links {
    source "https://github.com/example/alibi"
}
install-scripts {
    platforms arm64-darwin x86_64-linux x64-mingw-ucrt
}
```
<!-- SPDX-SnippetEnd -->

`name` is the word that people type. In a project with a gemspec, leave out `links` when the gemspec's `source_code_uri` is an address in the repository. [`install-scripts`](../reference/fledge-kdl.md#install-scripts) lists what fledge refuses.

## Upload them with a release

Build the app for each platform, as [Build your app for every platform](every-platform.md) shows. Each build writes `install.sh` and `install.ps1` beside the archive. They are the same files from each, so upload them once, from any of the builds. A release needs these files, with the names that they have in `dist`:

- `install.sh` and `install.ps1`
- for each platform that you list, the archive and its `.sha256`, such as `alibi-x86_64-linux.tar.gz` and `alibi-x86_64-linux.tar.gz.sha256`

Tag the release with a `v` and the version, such as `v1.2.3`, or the version alone, such as `1.2.3`. The scripts install from the release that GitHub calls the latest, and a person who gives `--version` gets the release with that tag.

> [!WARNING]
> Upload every file before you publish the release. From the moment that it is the newest, the scripts install from it, and they stop on a computer whose archive it lacks. GitHub doesn't count a draft or a prerelease as the newest, so you can fill a draft first.

## Put the lines on your website

For macOS and Linux:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```sh
curl -fsSL https://github.com/example/alibi/releases/latest/download/install.sh | sh
```
<!-- SPDX-SnippetEnd -->

For Windows, in PowerShell:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```powershell
irm https://github.com/example/alibi/releases/latest/download/install.ps1 | iex
```
<!-- SPDX-SnippetEnd -->

A new Ubuntu Desktop and Alpine have `wget` and no `curl`. Give people on Linux this line too:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```sh
wget -qO- https://github.com/example/alibi/releases/latest/download/install.sh | sh
```
<!-- SPDX-SnippetEnd -->

## Install one version, or into another folder

Each script takes two options. For `install.sh`, write them after `sh -s --`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```sh
curl -fsSL https://github.com/example/alibi/releases/latest/download/install.sh | sh -s -- --version 1.2.3 --install-dir ~/alibi
```
<!-- SPDX-SnippetEnd -->

For `install.ps1`, PowerShell has to make a script block of what it downloads, since `iex` takes no options for it:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```powershell
& ([scriptblock]::Create((irm https://github.com/example/alibi/releases/latest/download/install.ps1))) -Version 1.2.3 -InstallDir C:\alibi
```
<!-- SPDX-SnippetEnd -->

| `install.sh` | `install.ps1` | What it does |
| - | - | - |
| `--version VERSION` | `-Version VERSION` | installs that version, with or without a `v` before it, and not the newest |
| `--install-dir FOLDER` | `-InstallDir FOLDER` | installs into the folder, which has to be empty, missing, or one that the script installed the app into |
| `--help` | `-Help` | prints what the script does, and installs nothing |

All of the app then goes in that folder. The command is in its `bin` on macOS and Linux, and in its `current` on Windows. A person who chose a folder gives it again when they upgrade.

## Install it in a CI job

The scripts never ask a question, so the same line works in a CI job, and one that can't install the app fails the job's step. The steps after it need the command's folder on their `PATH`. In GitHub Actions, on macOS and Linux:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```yaml
- shell: bash
  run: |
    curl -fsSL https://github.com/example/alibi/releases/latest/download/install.sh | sh -s -- --version 1.2.3
    echo "$HOME/.local/bin" >> "$GITHUB_PATH"
- run: alibi --help
```
<!-- SPDX-SnippetEnd -->

With `shell: bash`, the step also fails when `curl` can't get the script, since GitHub then runs bash with `pipefail`. On Windows:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```yaml
- shell: powershell
  run: |
    & ([scriptblock]::Create((irm https://github.com/example/alibi/releases/latest/download/install.ps1))) -Version 1.2.3
    "$env:LOCALAPPDATA\Programs\alibi\current" | Out-File $env:GITHUB_PATH -Append -Encoding utf8
- run: alibi --help
```
<!-- SPDX-SnippetEnd -->

## Rename or move the repository

> [!WARNING]
> Think before you rename the repository on GitHub, or move it to another account. Each script installs from the address that your `fledge.kdl` had when you built it, and takes an app that came from another address for someone else's. A person who has your app and runs the new line is told where the app came from and how to remove it, and has to remove it before the script installs it again. A change of capitals alone is no change.

## What the scripts do

This section is for a person who wants to know before they run one. You can link to it from your website.

To read a script first, download it, open it, and then run the file:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```sh
curl -fsSLO https://github.com/example/alibi/releases/latest/download/install.sh
less install.sh
sh install.sh
```
<!-- SPDX-SnippetEnd -->

On Windows:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```powershell
irm https://github.com/example/alibi/releases/latest/download/install.ps1 -OutFile install.ps1
notepad install.ps1
powershell -ExecutionPolicy Bypass -File install.ps1
```
<!-- SPDX-SnippetEnd -->

A script takes these steps, and says what it downloads, from where, and which folders it writes in:

1. It finds out the computer's system, processor, and, on Linux, C library. When the app has no build for it, or the system is too old, the script says so and stops.
2. It stops when something that it didn't install is where the app or its command would go, and when the app there came from another repository's address.
3. It downloads the archive and its checksum from the release, and stops unless the archive's SHA-256 is the one in the checksum.
4. It unpacks the archive into a new folder, and starts the Ruby in it once, with nothing to run, to learn whether the app can run on this computer.
5. It has the command start the new version, and then deletes the versions before it.
6. It says when another program of the command's name is on the computer, which of the two runs, and how to remove the app.

| | macOS and Linux | Windows |
| - | - | - |
| The app | `~/.local/opt/alibi` | `%LOCALAPPDATA%\Programs\alibi` |
| What a shell finds | a link to the program, `~/.local/bin/alibi` | the folder `%LOCALAPPDATA%\Programs\alibi\current`, which the script puts first on your user `Path` |

An app of one command is installed under the command's name, and an app of several commands under the app's `name`. An upgrade from a release whose commands were others moves the app, unless the person chose a folder.

- **It doesn't need an administrator,** and writes nothing outside those places but a temporary folder, which it deletes.
- **It doesn't change your shell's files.** When your shell doesn't look in `~/.local/bin`, `install.sh` prints a line that puts the folder on your `PATH`, for you to run. For a shell that it doesn't know, it says which folder to put there.
- **Your `ruby`, `gem`, and `bundle` stay the ones you had.** The app has its own in its folder, which isn't on your `PATH`.
- **A script that arrives in part does nothing,** since the shell runs none of it before it has read the end.
- **When it fails, the version you had still works.** It stays whole until the new one has started. When a step after that fails, the script says that the new version is installed, and what went wrong.
- **Close the app before you upgrade it.** On macOS and Linux, an upgrade deletes the version that a running program uses. On Windows, the script doesn't upgrade an app while it runs.

The checksum comes from the same release as the archive. It shows that the archive arrived whole, and can't show that the release is its developer's.

`install.sh` needs `tar`, `gzip`, `curl` or `wget`, and `sha256sum` or `shasum`. macOS has them. A Linux that lacks one, as many container images do, has it in its package manager, and the script says which is missing. `install.ps1` runs on the PowerShell that comes with Windows, and on PowerShell 7.

## Remove the app

Each script leaves what removes the app in the app's folder, `uninstall.sh` on macOS and Linux and `uninstall.ps1` on Windows, and ends with the line that runs it. It removes what the script put there: files that you added to the folder stay. For `alibi`, on macOS and Linux:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```sh
sh ~/.local/opt/alibi/uninstall.sh
```
<!-- SPDX-SnippetEnd -->

On Windows, in PowerShell, which also takes the folder off your user `Path`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```powershell
iex (Get-Content -Raw -LiteralPath "$env:LOCALAPPDATA\Programs\alibi\uninstall.ps1")
```
<!-- SPDX-SnippetEnd -->

If you ran the line that put `~/.local/bin` on your `PATH`, it stays in your shell's file, where other programs may use it.
