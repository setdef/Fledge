# Publish your app to package registries

Developers install the tools they work with through a package manager, such as `gem install rdoculous`. `fledge build` can write your app as a package that holds it whole, so that a person who installs it doesn't need a compiler, Bundler, or any Ruby beyond the one their package manager runs on. You publish the package with the package manager's tool; fledge publishes nothing.

This guide publishes a console app, `alibi`, to RubyGems. A windowed app can't be a package: ship it with [installers](windowed-app.md).

## Ask for the gem

Name the gem in `fledge.kdl`, with the description, publisher, and license its page shows:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
version "1.2.3"
description "Checks alibis"
publisher "Example, Inc."
homepage "https://example.com/alibi"
license "MIT"
links {
    source "https://github.com/example/alibi"
}
packages {
    rubygems "alibi"
}
```
<!-- SPDX-SnippetEnd -->

In a project with a gemspec, leave out what the gemspec says already: fledge takes the version, the description (`summary`), the publisher (`authors`), the homepage, the license (`licenses`), and the links (`metadata`) from it. [`packages`](../reference/fledge-kdl.md#packages) lists what fledge refuses, and the command the gem installs.

> [!WARNING]
> Don't give the app's gem the name of a library gem you publish. On a platform that has one, RubyGems installs a platform's gem in place of the gem for every platform of the same name and version, so `gem install` would give your library's users the app, which they can't `require`. Use another name, such as `alibi-app`. The command stays `alibi`.

## Build and try it

Run `fledge build` on a computer of each platform you publish for. On x86-64 Linux with glibc, it writes the gem beside the archive:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge build
/home/you/alibi/dist/Alibi-x86_64-linux.tar.gz
/home/you/alibi/dist/alibi-1.2.3-x86_64-linux-gnu.gem
```
<!-- SPDX-SnippetEnd -->

Install the gem from its file, and run the command:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ gem install ./dist/alibi-1.2.3-x86_64-linux-gnu.gem
$ alibi --help
```
<!-- SPDX-SnippetEnd -->

## Publish it

Push each platform's gem with [`gem push`](https://guides.rubygems.org/publishing/):

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ gem push dist/alibi-1.2.3-x86_64-linux-gnu.gem
```
<!-- SPDX-SnippetEnd -->

A person then installs it with `gem install alibi`, and gets the gem of their platform. On a platform you didn't push a gem for, the install fails. RubyGems.org takes a gem of up to 500 MB.

## What differs from the archive

The command runs your app as its program in the archive does, with these differences:

- RubyGems starts Ruby once to run the command before the app starts.
- On Windows, the command's Ruby stays running until the app exits, and returns its status. The command is a batch file, as every gem's is, so `cmd.exe` reads `%`, `&`, and `^` in an argument before your app receives it.
