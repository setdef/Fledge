# Install Fledge

In this guide, you install `fledge` on your computer: as a gem, with a package manager, or from a release's archive. The guide also says how to upgrade it, remove it, and change from one way of installing it to another. Each way installs the same app, which is built with Fledge itself: `fledge`, the Ruby it runs on, and Fledge's gems, in one folder. None of them compiles anything. The gem goes into a Ruby you have, whose `gem` command installs it. The other ways need no Ruby, and leave the `ruby`, `gem`, and `bundle` that your shell finds as they are.

## Choose how to install it

| Install it with | On | When |
| - | - | - |
| [The gem](#install-it-as-a-gem) | every computer in [the table of archives](#pick-the-archive-for-your-computer) | you have Ruby, or a project should list Fledge in its `Gemfile` |
| [Homebrew](#install-it-with-homebrew) | macOS 26 or later on Apple silicon, or Linux with glibc: 2.28 or later on x86-64, 2.39 or later on ARM64 | you install your other tools with Homebrew |
| [Scoop](#install-it-with-scoop) | Windows 11 on x64 | you install your other tools with Scoop |
| [mise](#install-it-with-mise) | every computer in [the table of archives](#pick-the-archive-for-your-computer) | everyone who works on a project, and its CI, should build with one version of Fledge |
| [The archive](#install-it-from-the-archive) | every computer in that table | you use none of these package managers |

Homebrew and Scoop install the newest release. For another one, use the gem, mise, or the archive. Fledge has no app for an Intel Mac.

## Install it as a gem

With Ruby installed, on macOS, Linux, or Windows, run:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```sh
gem install fledge
```
<!-- SPDX-SnippetEnd -->

`fledge --version` then prints `fledge` and the version. The gem holds the folder that your computer's archive holds, with a command that starts it. It doesn't depend on any other gem, so RubyGems installs only this one, and compiles nothing. Your Ruby only starts the app, which runs on the Ruby inside it, so your Ruby can be older than the 4.1 of Fledge's apps.

RubyGems picks the gem for your Ruby's platform, which `gem env platform` prints, and it has to be able to tell that platform's gem from the others:

| Your Ruby is on | It needs |
| - | - |
| macOS on Apple silicon | a Ruby built for `arm64`, not for an Intel Mac |
| Linux with glibc | RubyGems 3.2.3 or later |
| Linux with musl | RubyGems 3.3.21 or later |
| Windows | a `mingw-ucrt` Ruby, as RubyInstaller 3.1 and later are |

`gem --version` prints your RubyGems' version. With an older one on Linux with glibc, `gem install` stops and says that `fledge requires RubyGems version >= 3.3.21`: [update RubyGems](packages.md#update-rubygems-on-glibc).

> [!WARNING]
> **On Linux with musl, an older RubyGems installs the glibc gem.** `gem install` succeeds, and `fledge` then stops with `can't start the app` and `No such file or directory`. Run `gem uninstall fledge`, update RubyGems with `gem update --system 3.3.21`, and install again.

RubyGems also can't tell an older system from a newer one. It installs the gem on a system older than [the archive's](#pick-the-archive-for-your-computer), where `fledge` doesn't start, and says what the archive's `fledge` says there, such as ``version `GLIBC_2.38' not found``, or `statx: symbol not found` with musl.

On a platform that Fledge has no app for, such as an Intel Mac or FreeBSD, `gem install fledge` stops before it installs a command, and says `fledge X.Y.Z wasn't installed`, with your platform. The same happens with a Ruby built for an Intel Mac that runs on Apple silicon.

A gem goes into the one Ruby whose `gem` command installed it. With a version manager, such as rbenv or mise, install it again in each Ruby you want `fledge` in. To install one release, give its number, 0.36.0 or later:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```sh
gem install fledge -v 0.36.0
```
<!-- SPDX-SnippetEnd -->

### Check the gem

Each release's `SHA256SUMS` lists its gems. To check one before you install it, download the gem and the list, check it, and install the file you checked. On macOS:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```sh
gem fetch fledge
curl -fLO https://github.com/setdef/Fledge/releases/latest/download/SHA256SUMS
shasum -a 256 --check --ignore-missing SHA256SUMS
gem install ./fledge-*.gem
```
<!-- SPDX-SnippetEnd -->

The check prints a line such as `fledge-0.36.0-arm64-darwin.gem: OK`. On Linux and Windows, check the `.gem` file as you [check an archive](#on-linux-or-macos), with its name in place of the archive's.

### In a project's `Gemfile`

A project can list Fledge in its `Gemfile`, so that `Gemfile.lock` pins one version for everyone who works on it. Put the line in a group, such as `development`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
group :development do
  gem "fledge"
end
```
<!-- SPDX-SnippetEnd -->

Then run `fledge` through Bundler:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```sh
bundle install
bundle exec fledge build
```
<!-- SPDX-SnippetEnd -->

`fledge build` ships only the default group, so it says `Leaving out the gem group development`, and the gem stays out of the app. The gem doesn't bring your project any other gem, so it never holds back the version of a gem that your app uses.

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
# Wrong: the app then holds the whole of Fledge, a second Ruby included.
gem "fledge"
```
<!-- SPDX-SnippetEnd -->

`fledge build` [warns of that](gem-sources.md#a-gem-that-holds-a-whole-app), and builds the app.

`bundle exec fledge build` needs a `Gemfile.lock` that has a checksum for its Bundler. A Bundler before 4.0.11, such as the 2.6 that comes with Ruby 3.4, records none, and `fledge build` stops with `has no checksum for bundler`. What to do depends on the oldest Ruby that runs Bundler in the project, on your computers, your CI, and your servers.

**Ruby 3.2 or later.** Lock the Bundler that Fledge carries, 4.1.4, and add your gems' checksums. Each computer's Bundler then installs 4.1.4 for this project:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```sh
bundle exec fledge bundle update --bundler
bundle exec fledge bundle lock --add-checksums
```
<!-- SPDX-SnippetEnd -->

**Ruby 3.0 or 3.1.** Bundler 4.1.4 doesn't run on these. Before you run the two commands for Ruby 3.2, run this on every computer that runs Bundler in the project. It brings Bundler 2.5.23, which carries on by itself when 4.1.4 won't install:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```sh
gem update --system 3.5.23
```
<!-- SPDX-SnippetEnd -->

> [!WARNING]
> **Don't run the two commands before that update.** With the Bundler that comes with Ruby 3.0, the second one fails, and every `bundle` command in the project fails after it. With Ruby 3.1's, both succeed, and `bundle install` then fails on the next computer. To undo them, restore `Gemfile.lock`, as with `git restore Gemfile.lock`.

**Ruby 2.7 or older, or a RubyGems that you can't update.** `gem update --system` doesn't work with the RubyGems of Debian and Ubuntu. Leave `fledge` out of the `Gemfile`, [install it another way](#choose-how-to-install-it), and lock Bundler 4.1.4 only for as long as a build takes. Commit `Gemfile.lock` first, since the last command discards its changes:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```sh
fledge bundle update --bundler
fledge bundle lock --add-checksums
fledge build
git restore Gemfile.lock
```
<!-- SPDX-SnippetEnd -->

For the others who work on the project:

- **Another platform.** `bundle install` adds the computer's platform to `Gemfile.lock` when it's missing. A CI job that installs with a frozen lockfile can't, and stops there with `wasn't installed`, so lock each of its platforms first, as with `bundle lock --add-platform x64-mingw-ucrt`.
- **Linux with glibc.** Each computer needs RubyGems 3.3.21 or later, as for [any app's gem](packages.md#with-an-older-rubygems-on-linux).
- **A computer that Fledge has no app for.** `bundle install` stops there, for the whole project. Give the line a group of its own, such as `group :fledge`, and on that computer leave the group out:

  <!-- SPDX-SnippetBegin -->
  <!--
    SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
    SPDX-License-Identifier: MIT-0
  -->
  ```sh
  bundle config set --local without fledge
  ```
  <!-- SPDX-SnippetEnd -->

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

> [!WARNING]
> **On ARM64 Linux with a glibc older than 2.39, such as Ubuntu 22.04's, `brew install` succeeds and `fledge` doesn't start.** It stops with ``version `GLIBC_2.38' not found``.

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
| the gem | `gem update fledge`, then `gem cleanup fledge` to remove the older versions. In a `Gemfile`: `bundle update fledge` | `gem uninstall fledge --all --executables`. In a `Gemfile`: take the line out and run `bundle install` first |
| Homebrew | `brew upgrade fledge` | `brew uninstall fledge` |
| Scoop | `scoop update fledge` | `scoop uninstall fledge` |
| mise | `mise upgrade`, or, for an exact `version`, write the newer one and run `mise install` | `mise unuse github:setdef/Fledge` in the project's folder, or `mise unuse --global github:setdef/Fledge` for the line in `~/.config/mise/config.toml` |
| the archive | put the newer release's folder in place of the old one, as [Update the app](install-a-console-app.md#update-the-app) shows, after you check its archive | delete the folder, and take it off your `PATH`, as [Remove the app](install-a-console-app.md#remove-the-app) shows |

After an upgrade, build your apps again: an app keeps the runtime it was built with. [The changelog](../../CHANGELOG.md) lists what changed in each release, and marks each breaking change.

Homebrew and Scoop don't look for newer releases each time you run them. To have the newest at once, run `brew update` or `scoop update` first. Scoop keeps the older version's folder until you run `scoop cleanup fledge`, and the archives it downloaded until you run `scoop cache rm fledge`.

`fledge` keeps the runtimes and gems it downloads in `~/.cache/fledge`, or, when `XDG_CACHE_HOME` is set, in the `fledge` folder there. Neither RubyGems nor a package manager deletes that folder: once you have removed `fledge`, delete it too.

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

   The list has one line for `fledge`. If it has more, each path shows how that one was installed, such as `scoop\shims\fledge.exe`, or the folder you unpacked an archive into. A gem's is in the folder that `gem environment` lists as `EXECUTABLE DIRECTORY`, or among a version manager's shims. Remove the ones you don't want.

If a project's `mise.toml` lists Fledge, leave the line there for the others who work on it: mise runs that version in the project's folder, and your other `fledge` runs everywhere else.

<a id="move-a-project-from-the-gem"></a>

## Move a project off a git tag

A project can have Fledge's source in its `Gemfile`, from a release before 0.32.0, as `gem "fledge", github: "setdef/Fledge", tag: "vX.Y.Z"`. Move it to the gem on RubyGems.org, or to an app you install on each computer:

1. To keep Fledge in the `Gemfile`, replace the line with the one in [In a project's `Gemfile`](#in-a-projects-gemfile). Otherwise, take the line out, and install the app [any other way](#choose-how-to-install-it). The first release with an app is 0.30.3, so a project on an older tag moves to a newer release at the same time. To pin its version for everyone who works on the project, put the release's number in `version` in the line in [Install it with mise](#install-it-with-mise), in the project's `mise.toml`.
2. Lock the project again, so that `Gemfile.lock` no longer lists the git source and what it depended on. `fledge build` refuses a lockfile the `Gemfile` has moved past. With the gem:

   <!-- SPDX-SnippetBegin -->
   <!--
     SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
     SPDX-License-Identifier: MIT-0
   -->
   ```sh
   bundle install
   ```
   <!-- SPDX-SnippetEnd -->

   With an installed app:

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
3. With an installed app, run `fledge build` where you ran `bundle exec fledge build`, in scripts and CI jobs too.

The app then holds only the gems your program's `Gemfile.lock` locks in the default group, and Fledge no longer pins your program's `bigdecimal` and `base64` to the older versions that its KDL reader needed.

## Next

[The tutorial](../tutorial.md) builds a two-line program into an app with the `fledge` you installed.
