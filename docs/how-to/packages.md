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

## Build the packages

A build writes the packages of one platform, beside the app's archive, so build the app for each platform you publish. One computer can do that for all of them. For the three platforms of this guide, on a Mac:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ fledge build
$ fledge build --target x86_64-linux
$ fledge build --target x64-mingw-ucrt
```
<!-- SPDX-SnippetEnd -->

The second build prints the paths of the archive and the packages for x86-64 Linux with glibc:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```text
/Users/you/alibi/dist/Alibi-x86_64-linux.tar.gz
/Users/you/alibi/dist/alibi-1.2.3-x86_64-linux-gnu.gem
/Users/you/alibi/dist/alibi-1.2.3.gem
/Users/you/alibi/dist/alibi-linux-x64-1.2.3.tgz
/Users/you/alibi/dist/alibi-1.2.3.tgz
/Users/you/alibi/dist/alibi-1.2.3-py3-none-manylinux_2_28_x86_64.whl
```
<!-- SPDX-SnippetEnd -->

[Build your app for every platform](every-platform.md) says which computers can build yours, and how to build on a CI service. A Windows computer writes packages for Windows alone.

## Try each package on its platform

Install each package on a computer of its platform before you publish it, since you can't replace a version once it is in a registry. On x86-64 Linux, install the gem from its file, and run the command:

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

## Check the notices of your gems

Each package holds your app's gems, and what they compile in, and the licenses of all of them are yours to comply with. Before you publish the first version, [include the notices of your app's gems](gem-notices.md). fledge writes none for them: [Your app's own gems](../reference/licensing.md#your-apps-own-gems) says what it does with a gem.

## Publish to RubyGems.org

Each build writes its platform's gem and `alibi-1.2.3.gem`, which is the same file from each, and which people get on a platform that you have no build for. Push every platform's gem with [`gem push`](https://guides.rubygems.org/publishing/), and then that one, once:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ gem push dist/alibi-1.2.3-arm64-darwin.gem
$ gem push dist/alibi-1.2.3-x86_64-linux-gnu.gem
$ gem push dist/alibi-1.2.3-x64-mingw-ucrt.gem
$ gem push dist/alibi-1.2.3.gem
```
<!-- SPDX-SnippetEnd -->

> [!WARNING]
> Push `alibi-1.2.3.gem` last. Until a platform's gem is on RubyGems.org, a person on that platform gets this one, and their install fails.

A person then installs your app with `gem install alibi`, or with `gem "alibi"` in a `Gemfile`, and gets the gem of their platform. A project that locks other platforms too can have it, such as [a phone app's](phones.md#before-you-start), which locks `ruby`. RubyGems.org takes a gem of up to 500 MB.

### On a platform without a build

`gem install` and `bundle install` stop, and install no command. Among what RubyGems prints of a failed install, a person reads:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```text
alibi 1.2.3 wasn't installed. This gem is for computers that alibi has no build for, and has no app in it.

This computer's platform is aarch64-linux-gnu. To list the platforms that alibi has builds for, run this ("ruby" in the list is this gem):

    gem list --remote --exact alibi

If aarch64-linux-gnu is in the list, run these in your project, whose Gemfile.lock lacks it:

    bundle lock --add-platform aarch64-linux-gnu
    bundle install

If it isn't, alibi can't be installed on this computer.
```
<!-- SPDX-SnippetEnd -->

On Windows, a person whose Ruby is RubyInstaller's and who has no MSYS2 reads `MSYS2 could not be found. Please run 'ridk install'` instead, since RubyInstaller stops the install first. MSYS2 doesn't help them: your app has no build for their Windows.

### With an older RubyGems on Linux

On Linux with glibc, `gem install`, `bundle add`, and `bundle install` work with your gem on RubyGems 3.3.21 or later. With an older one:

| Command | What it does |
| - | - |
| `gem install alibi` | works with RubyGems 3.2.3 or later |
| `bundle add alibi` | fails |
| `bundle install`, when `Gemfile.lock` doesn't list your gem yet | works with RubyGems 3.2.0 or later and Bundler 2.3.21 or older |
| `bundle install`, when `Gemfile.lock` lists your gem and it isn't installed | fails, whichever command or computer wrote `Gemfile.lock` |

A command that fails doesn't install your app. Ubuntu 22.04, Debian 11 and 12, and AlmaLinux 9 come with a RubyGems from 3.2.0 to 3.3.20, and with a Bundler older than 2.3.21. AlmaLinux 8 (RubyGems 2.7.6.3) and Ubuntu 20.04 (3.1.2) come with a RubyGems older than 3.2.0, where `bundle install` and `bundle add` fail, and `gem install` can stop.

`gem install` says `Could not find a valid gem 'alibi'`, or:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```text
ERROR:  Error installing alibi:
	alibi requires RubyGems version >= 3.3.21. The current RubyGems version is 3.1.2. Try 'gem update --system' to update RubyGems itself.
```
<!-- SPDX-SnippetEnd -->

`bundle add` and `bundle install` say one of these:

- with a RubyGems older than 3.2.0: `alibi-1.2.3-x86_64-linux-musl requires rubygems version >= 3.3.21, which is incompatible with the current version, 3.1.2`. The platform in it needn't be theirs.
- with RubyGems 3.2.0 or later and Bundler 2.3.21 or older: `Your bundle is locked to alibi (1.2.3-x86_64-linux)`, and that the version `could not be found` or `can no longer be found`
- with Bundler 2.3.22 or later: `Gem::RemoteFetcher::FetchError bad response Not Found 404`, with the address of `alibi-1.2.3-x86_64-linux.gem`, and `An error occurred while installing alibi (1.2.3)`

#### When `bundle add` fails

`bundle add` is why their install fails: `bundle install` installs your gem on the same computer, with the Bundler that its distribution comes with. Without updating anything, a person adds this line to their `Gemfile` and runs `bundle install`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
gem "alibi"
```
<!-- SPDX-SnippetEnd -->

If they have run `bundle add` already, it has written that line, and listed your gem in `Gemfile.lock`, so `bundle install` fails too. This installs your gem, and leaves their other gems at their versions:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ bundle update alibi
```
<!-- SPDX-SnippetEnd -->

The same command installs your gem wherever `bundle install` says that their bundle is locked to it, such as in a fresh copy of the project. Where Bundler may not change `Gemfile.lock`, as in a deployment, they update RubyGems.

#### Update RubyGems on glibc

With RubyGems 3.3.21 or later, every command works. Bundler 2.3.22 and later need it: a person has one after `gem update bundler`, and Bundler also switches to the version that a project's `Gemfile.lock` gives after `BUNDLED WITH`. On AlmaLinux 8 and 9, Debian 11 and 12, and Ubuntu 22.04, these commands update RubyGems:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ sudo gem install rubygems-update --version 3.3.21
$ sudo "$(command -v update_rubygems)"
```
<!-- SPDX-SnippetEnd -->

The second command gives `sudo` the path of `update_rubygems`, which `sudo` on AlmaLinux doesn't find by its name. `gem update --system` doesn't work with the RubyGems of Ubuntu and Debian; with a Ruby from elsewhere, run `gem update --system 3.3.21`. On AlmaLinux 8, `gem` then warns that it ignores `bigdecimal`, `io-console`, and other gems, and works.

Ubuntu 20.04's RubyGems can't be updated with these commands: `update_rubygems` stops with ``undefined method `rubyforge_project=' ``. A person there can install a newer Ruby beside Ubuntu's, such as with [mise](https://mise.jdx.dev/getting-started.html), and use its `gem` and `bundle`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ mise use --global ruby@3.4
```
<!-- SPDX-SnippetEnd -->

#### With musl

On Linux with musl, such as Alpine, a person needs RubyGems 3.3.21 or later, which Alpine 3.20 and later come with. Somebody on musl with an older one gets an app that can't start, or an earlier version of yours. Tell them to update RubyGems and install again:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```console
$ gem update --system 3.3.21
$ gem install alibi
```
<!-- SPDX-SnippetEnd -->

[The gem](../reference/fledge-kdl.md#the-gem) says why, and what `bundle install` does there.

## Publish to npm

Each build writes its platform's package and the main package, which is the same from each. Publish every platform's package with [`npm publish`](https://docs.npmjs.com/cli/commands/npm-publish), and then the main package once:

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
