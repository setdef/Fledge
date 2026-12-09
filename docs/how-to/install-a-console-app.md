# Install a console app by hand

A console app installs in two steps: unpack its archive where it is to live, and link its program into a folder on `PATH`. This guide shows both on macOS and Linux, for the people who install an app and for the developer who tells them how.

The examples install `greet`, the app the [tutorial](../tutorial.md) builds, from the archive `greet-x86_64-linux.tar.gz`. On a Mac the archive is `greet-arm64-darwin.tar.gz`, and the app's folder `greet-arm64-darwin`. A windowed app comes with installers instead: see [Make a windowed app](windowed-app.md).

## Unpack the app and link its program

Unpack the archive into a folder for programs you install, and link its program into a folder on `PATH`. This guide uses `~/.local/opt` and `~/.local/bin`:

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

## Link the program, not the app's folder

Put only the program's link in a folder on `PATH`. The app's `bin` folder holds the runtime's `ruby`, `gem`, and `rake`, among other programs:

> [!WARNING]
> Never add the app's `bin` folder to `PATH`. It puts the app's `ruby`, `gem`, and `rake` ahead of the ones you use for your work.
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

Nor copy the program out of its folder. A copy looks for its runtime beside itself, and fails to start. On Linux, the system can't load a library the app keeps in its `lib` folder:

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

On macOS, the program says it is incomplete and that its `fledge.cfg` is missing.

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
