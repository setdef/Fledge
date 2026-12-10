# Install a console app by hand

A console app installs in two steps: unpack its archive where it is to live, and put its program on `PATH`. On macOS and Linux you link the program into a folder on `PATH`; on Windows you put the app's folder itself on `PATH`. This guide shows both, for the people who install an app and for the developer who tells them how.

The examples install `greet`, the app the [tutorial](../tutorial.md) builds, from the archive `greet-x86_64-linux.tar.gz`. On a Mac the archive is `greet-arm64-darwin.tar.gz`, and the app's folder `greet-arm64-darwin`; on Windows, `greet-x64-mingw-ucrt.zip` and `greet-x64-mingw-ucrt`. A windowed app comes with installers instead: see [Make a windowed app](windowed-app.md).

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

The program follows the link back to its app folder, and starts the runtime that sits there. A link can be in any folder, `bin` included, and the app's folder can be anywhere, but the app's folder itself must not be named `bin` or `lib`: the program refuses to run from one, and says so.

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

On Windows, the app's folder holds one program, `greet.exe`; the runtime's programs are in its `ruby\bin` folder. So the app's folder itself can go on `PATH`. In PowerShell, unpack the archive, and add the app's folder to your user `PATH`, the one Windows keeps for your account:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
PS> Expand-Archive -LiteralPath greet-x64-mingw-ucrt.zip -DestinationPath "$HOME\.local\opt"
PS> $app = "$HOME\.local\opt\greet-x64-mingw-ucrt"
PS> [Environment]::SetEnvironmentVariable("Path", "$app;" + [Environment]::GetEnvironmentVariable("Path", "User"), "User")
PS> $env:Path = "$app;$env:Path"
```
<!-- SPDX-SnippetEnd -->

`Expand-Archive` makes `$HOME\.local\opt` when it doesn't exist. The third command keeps the folder on your user `PATH`, for the terminals you open from then on, and the fourth adds it to the terminal you have open. Run the program by its name:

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
> Never change `PATH` with `setx`. It writes all of `PATH`, the system's folders included, into your user `PATH`, and cuts what passes 1,024 characters, so a long `PATH` loses folders:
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

If you install several apps, you can keep one folder on `PATH` for all of them, as `~/.local/bin` is on macOS and Linux, and put a shim in it for each program: a one-line batch file that runs the program with your arguments. Write the shim, and add its folder to your user `PATH` once:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
PS> New-Item -ItemType Directory -Force "$HOME\.local\bin" | Out-Null
PS> Set-Content "$HOME\.local\bin\greet.cmd" '@"%USERPROFILE%\.local\opt\greet-x64-mingw-ucrt\greet.exe" %*'
PS> $bin = "$HOME\.local\bin"
PS> [Environment]::SetEnvironmentVariable("Path", "$bin;" + [Environment]::GetEnvironmentVariable("Path", "User"), "User")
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

Don't copy the program out of its folder. A copy looks for its runtime beside itself, and fails to start. On Linux, the system can't load a library the app keeps in its `lib` folder:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ # Wrong: the copy has no runtime beside it.
$ cp ~/.local/opt/greet-x86_64-linux/greet /tmp/greet-copy
$ /tmp/greet-copy Ada
/tmp/greet-copy: error while loading shared libraries: libcrypt.so.2: cannot open shared object file: No such file or directory
```
<!-- SPDX-SnippetEnd -->

On macOS and Windows, the program says it is incomplete and that its `fledge.cfg` is missing.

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

On Windows, delete the app's folder, and take it off your user `PATH`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
PS> $app = "$HOME\.local\opt\greet-x64-mingw-ucrt"
PS> Remove-Item -Recurse -Force $app
PS> $path = [Environment]::GetEnvironmentVariable("Path", "User") -split ";" | Where-Object { $_ -ne $app }
PS> [Environment]::SetEnvironmentVariable("Path", $path -join ";", "User")
```
<!-- SPDX-SnippetEnd -->

If you use a shim, leave `PATH` as it is, and delete the shim with the folder: `Remove-Item "$HOME\.local\bin\greet.cmd"`.
