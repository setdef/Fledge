# Publish your app to package registries

Developers install the tools they work with through a package manager, such as `gem install rdoculous`, `npx alibi`, or `uv tool install alibi`. `fledge build` can write your app as a package that holds it whole, so that a person who installs it doesn't need a compiler or Bundler, and needs a Ruby only to run `gem`. You publish the package with the package manager's tool; fledge publishes nothing.

This guide publishes a console app, `alibi`, to RubyGems, npm, and PyPI. Ask for one, or any of them together. A windowed app can't be a package: ship it with [installers](windowed-app.md). Homebrew, Scoop, WinGet, and mise need no package: they install the app from its archive, as [Publish your app through Homebrew, Scoop, WinGet, or mise](package-managers.md) shows.

## Ask for the packages

Name each package in `fledge.kdl`, with the description, publisher, and license its page shows:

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
    npm "alibi" {
        platforms arm64-darwin x86_64-linux x64-mingw-ucrt
    }
    pypi "alibi"
}
```
<!-- SPDX-SnippetEnd -->

In a project with a gemspec, leave out what the gemspec says already: fledge takes the version, the description (`summary`), the publisher (`authors`), the homepage, the license (`licenses`), and the links (`metadata`) from it. npm's `platforms` lists every platform you publish. npm and PyPI show the project's `README.md` as the package's page. [`packages`](../reference/fledge-kdl.md#packages) lists what fledge refuses, and the command a package installs.

> [!WARNING]
> Don't give the app's gem the name of a library gem you publish. On a platform that has one, RubyGems installs a platform's gem in place of the gem for every platform of the same name and version, so `gem install` would give your library's users the app, which they can't `require`. Use another name, such as `alibi-app`. The command stays `alibi`.

## Build and try them

Run `fledge build` on a computer of each platform you publish for. On x86-64 Linux with glibc, it writes the packages beside the archive:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge build
/home/you/alibi/dist/Alibi-x86_64-linux.tar.gz
/home/you/alibi/dist/alibi-1.2.3-x86_64-linux-gnu.gem
/home/you/alibi/dist/alibi-linux-x64-1.2.3.tgz
/home/you/alibi/dist/alibi-1.2.3.tgz
/home/you/alibi/dist/alibi-1.2.3-py3-none-manylinux_2_28_x86_64.whl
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

Install the wheel with `uv tool install`, `pipx install`, or `pip install` in a virtual environment:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ uv tool install ./dist/alibi-1.2.3-py3-none-manylinux_2_28_x86_64.whl
$ alibi --help
```
<!-- SPDX-SnippetEnd -->

Install both npm packages together, the platform's and the main one:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ npm install --global ./dist/alibi-linux-x64-1.2.3.tgz ./dist/alibi-1.2.3.tgz
$ alibi --help
```
<!-- SPDX-SnippetEnd -->

## Publish to RubyGems.org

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

## Publish to npm

Each platform's build writes its platform's package and the main package, which is the same from each. Publish every platform's package with [`npm publish`](https://docs.npmjs.com/cli/commands/npm-publish), and then the main package once:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ npm publish ./dist/alibi-linux-x64-1.2.3.tgz
$ npm publish ./dist/alibi-darwin-arm64-1.2.3.tgz
$ npm publish ./dist/alibi-win32-x64-1.2.3.tgz
$ npm publish ./dist/alibi-1.2.3.tgz
```
<!-- SPDX-SnippetEnd -->

For a name with a scope, such as `@example/alibi`, add `--access public` to each: npm publishes a scoped package as private without it.

> [!WARNING]
> Publish a package for every platform `platforms` lists, before the main package. npm says nothing when one is missing, and the command then fails on that platform; Yarn 1 fails to install on every platform.

A person then installs it with `npm install alibi`, `pnpm add alibi`, or `yarn add alibi`, or runs it once with `npx alibi`. When the command's name isn't the package's, as with `npm "alibi-app"` and a command named `alibi`, they run `npx --package alibi-app alibi`.

## Publish to PyPI

Upload each platform's wheel with [`uv publish`](https://docs.astral.sh/uv/guides/package/#publishing-your-package), naming the wheel:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ uv publish dist/alibi-1.2.3-py3-none-manylinux_2_28_x86_64.whl
```
<!-- SPDX-SnippetEnd -->

> [!WARNING]
> Don't run `uv publish` with no file. It uploads what is in `dist`, and would take your app's `.tar.gz` archive for a Python source distribution.

A person then installs it with `uv tool install alibi` or `pipx install alibi`, or runs it once with `uvx alibi` or `pipx run alibi`. When the command's name isn't the package's, as with `pypi "alibi-app"` and a command named `alibi`, they name both: `uvx --from alibi-app alibi` or `pipx run --spec alibi-app alibi`. On a platform you didn't upload a wheel for, the install fails. PyPI takes a file of up to 100 MB.

## What differs from the archive

A command runs your app as its program in the archive does, with these differences:

- **A gem:** RubyGems starts Ruby once to run the command before the app starts. On Windows, the command's Ruby stays running until the app exits, and returns its status. The command is a batch file, as every gem's is, so `cmd.exe` reads `%`, `&`, and `^` in an argument before your app receives it.
- **A wheel or an npm package:** the app holds copies in place of symbolic links, and Ruby's library under one name ([Symbolic links in a wheel or an npm package](../reference/differences.md#symbolic-links-in-a-wheel-or-an-npm-package)).
- **An npm package:** Node starts before the app. On Windows, and on a Node without `process.execve`, Node stays running until the app exits, and returns its status. npm renames a `.gitignore` in the app to `.npmignore`.
- **A wheel:** on Windows, the command starts Python, which stays running until the app exits, and returns its status.
