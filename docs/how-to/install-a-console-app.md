# Install a console app by hand

A console app installs in two steps: unpack its archive where it is to live, and put its program on `PATH`. On macOS and Linux you link the program into a folder on `PATH`; on Windows you put the app's folder itself on `PATH`. This guide shows both, for the people who install an app and for the developer who tells them how.

The examples install `greet`, the app the [tutorial](../tutorial.md) builds, from the archive `greet-x86_64-linux.tar.gz`. On a Mac the archive is `greet-arm64-darwin.tar.gz`, and the app's folder `greet-arm64-darwin`; on Windows, `greet-x64-mingw-ucrt.zip` and `greet-x64-mingw-ucrt`. A windowed app comes with installers instead: see [Make a windowed app](windowed-app.md). A console app can also come as a package that does both steps, for [`apt` on Debian and Ubuntu](#install-a-deb-on-debian-or-ubuntu) or for [`dnf` on Fedora and Red Hat Enterprise Linux](#install-an-rpm-on-fedora-or-red-hat-enterprise-linux). To have a script do these steps for your users, see [Let people install your app with one line](install-scripts.md). To have a package manager do them, see [Publish your app through Homebrew, Scoop, WinGet, or mise](package-managers.md).

## Install a .deb on Debian or Ubuntu

A `.deb` puts the app under `/usr/lib` and its command in `/usr/bin`, for everyone on the computer. The developer asks for it in `fledge.kdl`, [names the command](../reference/fledge-kdl.md#a-deb-of-a-console-app), which also names the package, and says what the app is and who publishes it, as `apt show` tells them. A gemspec can say the version, description, and publisher instead:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
name "greet"
version "1.0.0"
installers deb
description "Greets you"
publisher "Example, Inc."
```
<!-- SPDX-SnippetEnd -->

`fledge build` then writes `dist/greet-x86_64-linux.deb` beside the archive. The person who has the file installs it, and runs `greet`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ sudo apt install ./greet-x86_64-linux.deb
$ greet Ada
Hello, Ada!
```
<!-- SPDX-SnippetEnd -->

Keep the `./`: without it, `apt` looks for a package of that name in its sources. On a system whose glibc is older than the app needs, `apt` refuses the package and names the `libc6` it lacks. It also refuses one whose command [another program has](../reference/fledge-kdl.md#a-deb-of-a-console-app), or whose package name another app has.

To upgrade, install the newer version's `.deb` the same way. To remove the app, give `apt` the package's name:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ sudo apt remove greet
```
<!-- SPDX-SnippetEnd -->

## Install an .rpm on Fedora or Red Hat Enterprise Linux

An `.rpm` does the same for people on Fedora 44 and later, on Red Hat Enterprise Linux 8, 9, and 10, and on the systems built from them, such as AlmaLinux. The developer asks for both in the same `fledge.kdl`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
installers deb rpm
```
<!-- SPDX-SnippetEnd -->

`fledge build` then writes `dist/greet-x86_64-linux.rpm` too. The person who has the file installs it, and runs `greet`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ sudo dnf install ./greet-x86_64-linux.rpm
$ greet Ada
Hello, Ada!
```
<!-- SPDX-SnippetEnd -->

Keep the `./` here too. On a system whose glibc is older than the app needs, `dnf` refuses the package, with a line such as `nothing provides glibc >= 2.39`. On ARM64, that is Red Hat Enterprise Linux 8 and 9, unless the app is built on [the opt-in runtime](../reference/platforms.md#the-oldest-linux-an-app-runs-on). `dnf` also fails to install a package whose command [another program has](../reference/fledge-kdl.md#the-rpm), or whose package name another app has.

To upgrade, install the newer version's `.rpm` the same way. To remove the app, give `dnf` the package's name:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ sudo dnf remove greet
```
<!-- SPDX-SnippetEnd -->

### An .rpm that nobody signed

`fledge build` doesn't sign the package. `dnf install` installs an unsigned file, and on Fedora 45 says that it skipped the check of a signature:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```
Warning: skipped OpenPGP checks for 1 package from repository: @commandline
```
<!-- SPDX-SnippetEnd -->

`rpm -i` on Fedora 45 refuses the file, and says `does not verify: no signature`. Tell people to use `dnf`.

A signature lets a person check that the file came from you, once they have your public key. RPM's `rpmsign` program adds one to a finished `.rpm`, with your OpenPGP key: see RPM's [manual page for rpmsign](https://github.com/rpm-software-management/rpm/blob/master/docs/man/rpmsign.1.scd) and its [list of what a package's signatures cover](https://github.com/rpm-software-management/rpm/blob/master/docs/manual/signatures_digests.md). Signing changes the file, so publish the SHA-256 of the signed file, and not the one in the `.sha256` file that `fledge build` wrote.

## Unpack the app and link its program

On macOS and Linux, unpack the archive into a folder for programs you install, and link its program into a folder on `PATH`. This guide uses `~/.local/opt` and `~/.local/bin`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ mkdir -p ~/.local/opt ~/.local/bin
$ tar -xzf greet-x86_64-linux.tar.gz -C ~/.local/opt
$ ln -s ~/.local/opt/greet-x86_64-linux/greet ~/.local/bin/greet
```
<!-- SPDX-SnippetEnd -->

The first command makes both folders, and does nothing for one that exists. The app stays in `~/.local/opt/greet-x86_64-linux`, which holds its runtime, and `~/.local/bin/greet` is a link to its program. Write the link's target as a full path: a relative target is read from the link's folder, not from where you ran `ln`.

Run the program by its name:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ greet Ada
Hello, Ada!
```
<!-- SPDX-SnippetEnd -->

The program follows the link back to its app folder, and starts the runtime that sits there. A link can be in any folder, and the app's folder can be anywhere, with any name.

## When the shell can't find it

If the shell says `greet` is not found, the link's folder is not on `PATH`. Some systems put `~/.local/bin` there when it exists, and some don't. Add it in your shell's startup file, such as `~/.zshrc` or `~/.bashrc`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```sh
export PATH="$HOME/.local/bin:$PATH"
```
<!-- SPDX-SnippetEnd -->

Open a new terminal, so that the shell reads the file again.

## Install on Windows

On Windows, the app's folder holds one program, `greet.exe`; the runtime's programs are in its `ruby\bin` folder. So the app's folder itself can go on `PATH`. In PowerShell, unpack the archive, and add the app's folder to your user `Path`, the one Windows keeps for your account in the registry:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
PS> Expand-Archive -LiteralPath greet-x64-mingw-ucrt.zip -DestinationPath "$HOME\.local\opt"
PS> $app = "$HOME\.local\opt\greet-x64-mingw-ucrt"
PS> $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey("Environment", $true)
PS> $kind = if ($key.GetValue("Path")) { $key.GetValueKind("Path") } else { "ExpandString" }
PS> $key.SetValue("Path", "$app;" + $key.GetValue("Path", "", "DoNotExpandEnvironmentNames"), $kind)
PS> Add-Type -Namespace Win32 -Name Broadcast -MemberDefinition '[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr SendMessageTimeout(IntPtr window, uint message, UIntPtr wParam, string lParam, uint flags, uint timeout, IntPtr result);'
PS> $null = [Win32.Broadcast]::SendMessageTimeout([IntPtr]0xffff, 0x1A, [UIntPtr]::Zero, "Environment", 2, 5000, [IntPtr]::Zero)
PS> $env:Path = "$app;$env:Path"
```
<!-- SPDX-SnippetEnd -->

`Expand-Archive` makes `$HOME\.local\opt` when it doesn't exist. The registry commands put the folder first in your user `Path`, and keep the value's type and any reference in it, such as `%USERPROFILE%`, as they were. `SendMessageTimeout` tells File Explorer that your environment changed, so a terminal you open from then on, from the Start menu or File Explorer, finds `greet`. A terminal that is already open keeps the `PATH` it started with, and the last command adds the folder to this one. Run the program by its name:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
PS> greet Ada
Hello, Ada!
```
<!-- SPDX-SnippetEnd -->

> [!WARNING]
> Never change `PATH` with `setx`. It writes all of `PATH`, the system's folders included, into your user `Path`, and cuts what passes 1,024 characters, so a long `PATH` loses folders. `[Environment]::SetEnvironmentVariable("Path", ..., "User")` in Windows PowerShell does harm too: it reads your user `Path` with every reference such as `%USERPROFILE%` expanded, and writes it back as a plain string, so the references are gone for good:
>
> <!-- SPDX-SnippetBegin -->
> <!--
>   SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
>   SPDX-License-Identifier: MIT-0
> -->
> ```console
> > rem Wrong: in cmd.exe, this copies the whole PATH into yours, cut at 1,024 characters.
> > setx PATH "%USERPROFILE%\.local\opt\greet-x64-mingw-ucrt;%PATH%"
> ```
> <!-- SPDX-SnippetEnd -->

### One folder on PATH for several apps

If you install several apps, you can keep one folder on `PATH` for all of them, as `~/.local/bin` is on macOS and Linux, and put a shim in it for each program: a one-line batch file that runs the program with your arguments. Write the shim, and add its folder to your user `Path` once:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
PS> New-Item -ItemType Directory -Force "$HOME\.local\bin" | Out-Null
PS> Set-Content "$HOME\.local\bin\greet.cmd" '@"%USERPROFILE%\.local\opt\greet-x64-mingw-ucrt\greet.exe" %*'
PS> $bin = "$HOME\.local\bin"
PS> $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey("Environment", $true)
PS> $kind = if ($key.GetValue("Path")) { $key.GetValueKind("Path") } else { "ExpandString" }
PS> $key.SetValue("Path", "$bin;" + $key.GetValue("Path", "", "DoNotExpandEnvironmentNames"), $kind)
PS> Add-Type -Namespace Win32 -Name Broadcast -MemberDefinition '[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr SendMessageTimeout(IntPtr window, uint message, UIntPtr wParam, string lParam, uint flags, uint timeout, IntPtr result);'
PS> $null = [Win32.Broadcast]::SendMessageTimeout([IntPtr]0xffff, 0x1A, [UIntPtr]::Zero, "Environment", 2, 5000, [IntPtr]::Zero)
PS> $env:Path = "$bin;$env:Path"
PS> greet "Ada Lovelace"
Hello, Ada Lovelace!
```
<!-- SPDX-SnippetEnd -->

cmd.exe reads `%USERPROFILE%` each time it runs the shim, and `%*` stands for every argument you gave `greet`.

> [!WARNING]
> A batch file that runs a shim without `call` ends when the shim does, and skips the lines after it. Write `call greet Ada` in a batch file. Run from the app's folder on `PATH`, `greet.exe` needs no `call`.
>
> <!-- SPDX-SnippetBegin -->
> <!--
>   SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
>   SPDX-License-Identifier: MIT-0
> -->
> ```bat
> rem Wrong: the batch file ends with greet, and never prints "Done".
> greet Ada
> echo Done
> ```
> <!-- SPDX-SnippetEnd -->

## Keep the runtime's programs off PATH

The app's runtime comes with programs such as `ruby`, `gem`, and `rake`. They are in the app's `bin` folder on macOS and Linux, and in its `ruby\bin` folder on Windows.

> [!WARNING]
> Never add the runtime's folder of programs to `PATH`. It puts the app's `ruby`, `gem`, and `rake` ahead of the ones you use for your work.
>
> <!-- SPDX-SnippetBegin -->
> <!--
>   SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
>   SPDX-License-Identifier: MIT-0
> -->
> ```sh
> # Wrong: every ruby, gem, and rake you run is now greet's.
> export PATH="$HOME/.local/opt/greet-x86_64-linux/bin:$PATH"
> ```
> <!-- SPDX-SnippetEnd -->

## Leave the program in its folder

Don't copy the program out of its folder. A copy looks for its runtime beside itself, and fails to start. It says the app is incomplete and that its `fledge.cfg` is missing:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ # Wrong: the copy has no runtime beside it.
$ cp ~/.local/opt/greet-x86_64-linux/greet /tmp/greet-copy
$ /tmp/greet-copy Ada
greet-copy: this app is incomplete: /tmp/fledge.cfg is missing
```
<!-- SPDX-SnippetEnd -->

## Update the app

An archive's folder has the same name in every version, so remove the old folder before you unpack the next archive. Files the older version had and the next one lacks would otherwise stay. The link keeps working, since its target does not change:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ rm -rf ~/.local/opt/greet-x86_64-linux
$ tar -xzf greet-x86_64-linux.tar.gz -C ~/.local/opt
```
<!-- SPDX-SnippetEnd -->

On Windows, `Expand-Archive` refuses to unpack over the old folder's files, so remove the folder there too. Your `PATH`, and a shim, keep working, since the folder's path does not change:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
PS> Remove-Item -Recurse -Force "$HOME\.local\opt\greet-x64-mingw-ucrt"
PS> Expand-Archive -LiteralPath greet-x64-mingw-ucrt.zip -DestinationPath "$HOME\.local\opt"
```
<!-- SPDX-SnippetEnd -->

## Remove the app

Delete the link and the app's folder:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ rm ~/.local/bin/greet
$ rm -rf ~/.local/opt/greet-x86_64-linux
```
<!-- SPDX-SnippetEnd -->

On Windows, delete the app's folder, and take it off your user `Path`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
PS> $app = "$HOME\.local\opt\greet-x64-mingw-ucrt"
PS> Remove-Item -Recurse -Force $app
PS> $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey("Environment", $true)
PS> $path = $key.GetValue("Path", "", "DoNotExpandEnvironmentNames") -split ";" | Where-Object { $_ -ne $app }
PS> $key.SetValue("Path", $path -join ";", $key.GetValueKind("Path"))
PS> Add-Type -Namespace Win32 -Name Broadcast -MemberDefinition '[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr SendMessageTimeout(IntPtr window, uint message, UIntPtr wParam, string lParam, uint flags, uint timeout, IntPtr result);'
PS> $null = [Win32.Broadcast]::SendMessageTimeout([IntPtr]0xffff, 0x1A, [UIntPtr]::Zero, "Environment", 2, 5000, [IntPtr]::Zero)
```
<!-- SPDX-SnippetEnd -->

If you use a shim, leave `PATH` as it is, and delete the shim with the folder: `Remove-Item "$HOME\.local\bin\greet.cmd"`.
