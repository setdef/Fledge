# Publish your app through Homebrew, Scoop, WinGet, or mise

Homebrew, Scoop, WinGet, and mise each install a program from the archive that `fledge build` writes. You put the archives in a release, and tell the package manager where they are: in a file you write for Homebrew, Scoop, and WinGet, and in one line of your users' `mise.toml` for mise.

This guide publishes version 1.2.3 of a console app, `alibi`, from the releases of the GitHub repository `example/alibi`. RubyGems, npm, and PyPI take a package instead, which `fledge build` also writes: see [Publish your app to package registries](packages.md). To have people install the app from the same releases with no package manager, see [Let people install your app with one line](install-scripts.md). A windowed app comes with [installers](windowed-app.md).

## Put the archives in a release

Give the app the name that people type, in `fledge.kdl`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```kdl
name "alibi"
```
<!-- SPDX-SnippetEnd -->

The app's program and its archives take that name. Without `name`, the app of a project named `alibi` is `Alibi`, and so is its program, which nobody on Linux can start by typing `alibi`.

Build the app for each platform you publish. One computer can do that with `fledge build --target`, as [Build your app for every platform](every-platform.md) shows. Try each archive on its own system, and add it to the release `v1.2.3`, with the `.sha256` file that `fledge build` writes beside it. Keep the files' names, since mise picks an archive by its name:

| Platform | Archive |
| - | - |
| macOS on Apple silicon | `alibi-arm64-darwin.tar.gz` |
| Linux on x86-64 | `alibi-x86_64-linux.tar.gz` |
| Linux on ARM64 | `alibi-aarch64-linux.tar.gz` |
| Linux on x86-64, with musl | `alibi-x86_64-linux-musl.tar.gz` |
| Linux on ARM64, with musl | `alibi-aarch64-linux-musl.tar.gz` |
| Windows on x64 | `alibi-x64-mingw-ucrt.zip` |
| Windows on ARM64 | `alibi-aarch64-mingw-ucrt.zip` |

Leave out the platforms you don't publish for. Fledge can't build an app for an Intel Mac.

> [!WARNING]
> Keep the npm packages that `fledge build` writes out of the release. On Linux and Windows, mise picks one, such as `alibi-linux-x64-1.2.3.tgz`, over the archive. `mise install` succeeds, and `alibi` isn't found.

The archives hold your app's gems, whose licenses are yours to comply with. Before the first release, [include the notices of your app's gems](gem-notices.md).

An app runs only from its whole folder, which also holds a `ruby`, a `gem`, and a `bundle`. On `PATH`, those would run ahead of the ones your users have. With the files and the line in this guide, each package manager installs the whole folder, and the only command it gives your users is `alibi`.

## mise

[mise](https://mise.jdx.dev)'s [github backend](https://mise.jdx.dev/dev-tools/backends/github.html) installs a program from a GitHub release, and needs no file from you. Give your users this line, for a project's `mise.toml` or for `~/.config/mise/config.toml`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```toml
[tools]
"github:example/alibi" = { version = "1.2.3", strip_components = 1, bin_path = "." }
```
<!-- SPDX-SnippetEnd -->

They run `mise install`, and then `alibi`, or `mise exec -- alibi` in a shell where mise isn't activated. mise picks the archive for their system and processor, and checks it against the SHA-256 that GitHub records for each file of a release.

The two options tell mise where the program is:

- **With `strip_components = 1`,** mise leaves out the archive's top folder, such as `alibi-x86_64-linux`, so that `alibi` is at the top of the folder mise installs into.
- **With `bin_path = "."`,** mise puts that folder on `PATH`. Without it, on macOS and Linux, mise puts the app's `bin` there.

> [!WARNING]
> Without the options, on macOS and Linux, `mise install` succeeds, `alibi` isn't found, and `ruby`, `gem`, and `bundle` run the app's Ruby in place of the one your user had:
>
> <!-- SPDX-SnippetBegin -->
> <!--
>   SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
>   SPDX-License-Identifier: MIT-0
> -->
> ```toml
> [tools]
> # Wrong: mise puts the app's bin on PATH, which has ruby in it, and not alibi.
> "github:example/alibi" = "1.2.3"
> ```
> <!-- SPDX-SnippetEnd -->

With `version = "latest"`, mise installs the newest release that is at least a day old, unless your user sets another [`minimum_release_age`](https://mise.jdx.dev/configuration/settings.html#minimum_release_age).

### Computers with no archive in the release

mise installs the closest match it finds, even one that can't run:

- **On an Intel Mac,** mise installs the archive for Windows on x64, with no error, and `alibi` isn't found. When the release has no archive for Windows, `mise install` fails with `No matching asset found for platform macos-x64`.
- **On Linux with musl,** such as Alpine, mise installs the archive for glibc when the release has none for musl. The program can't start there, and the shell says it isn't found.

In a project whose developers have both kinds of Mac, add `os` to the line. mise then skips the app on an Intel Mac, and the project's other tools install:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```toml
[tools]
"github:example/alibi" = { version = "1.2.3", strip_components = 1, bin_path = ".", os = ["linux", "macos/arm64", "windows"] }
```
<!-- SPDX-SnippetEnd -->

To see which archive mise picks on each platform, run `mise lock` in a folder whose `mise.toml` has the line, and read the addresses it writes in `mise.lock`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```sh
mise lock --platform linux-x64,linux-arm64,linux-x64-musl,linux-arm64-musl,macos-arm64,windows-x64,windows-arm64
```
<!-- SPDX-SnippetEnd -->

## Homebrew

[Homebrew](https://brew.sh) installs the app on macOS and on Linux with glibc, from a formula in a repository of yours, called a [tap](https://docs.brew.sh/Taps). Homebrew's official repository, `homebrew/core`, takes only [programs it can build from source](https://docs.brew.sh/Acceptable-Formulae), and ones whose files are the same on every platform. Name the tap's repository `homebrew-` and a word, here `example/homebrew-tools`, and write `Formula/alibi.rb` in it:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
class Alibi < Formula
  desc "Checks alibis"
  homepage "https://github.com/example/alibi"
  license "MIT"

  on_macos do
    depends_on arch: :arm64
    url "https://github.com/example/alibi/releases/download/v1.2.3/alibi-arm64-darwin.tar.gz"
    sha256 "HASH FROM alibi-arm64-darwin.tar.gz.sha256"
  end

  on_linux do
    on_intel do
      url "https://github.com/example/alibi/releases/download/v1.2.3/alibi-x86_64-linux.tar.gz"
      sha256 "HASH FROM alibi-x86_64-linux.tar.gz.sha256"
    end
    on_arm do
      url "https://github.com/example/alibi/releases/download/v1.2.3/alibi-aarch64-linux.tar.gz"
      sha256 "HASH FROM alibi-aarch64-linux.tar.gz.sha256"
    end
  end

  def install
    libexec.install Dir["*"]
    bin.install_symlink libexec/"alibi"
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/alibi --version")
  end
end
```
<!-- SPDX-SnippetEnd -->

Replace each `HASH FROM` with the 64 digits at the start of that file. Homebrew takes the version from the addresses. `libexec` is a folder of the formula's that Homebrew keeps off `PATH`: the whole app goes there, and `bin` gets a link to its program. The test runs `alibi --version`; run another command there if your program has no such option. With `depends_on arch: :arm64`, `brew install` stops on an Intel Mac and says that the arm64 architecture is required.

Your users install it by its full name, which also tells Homebrew that they trust the formula:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```sh
brew install example/tools/alibi
```
<!-- SPDX-SnippetEnd -->

For the next version, change the version in each address, and each hash.

## Scoop

[Scoop](https://scoop.sh) installs the app on Windows, from a manifest in a repository of yours, called a [bucket](https://github.com/ScoopInstaller/Scoop/wiki/Buckets). Write `bucket/alibi.json` in it, here in `example/scoop-tools`:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```json
{
  "version": "1.2.3",
  "description": "Checks alibis",
  "homepage": "https://github.com/example/alibi",
  "license": "MIT",
  "architecture": {
    "64bit": {
      "url": "https://github.com/example/alibi/releases/download/v1.2.3/alibi-x64-mingw-ucrt.zip",
      "hash": "HASH FROM alibi-x64-mingw-ucrt.zip.sha256",
      "extract_dir": "alibi-x64-mingw-ucrt"
    },
    "arm64": {
      "url": "https://github.com/example/alibi/releases/download/v1.2.3/alibi-aarch64-mingw-ucrt.zip",
      "hash": "HASH FROM alibi-aarch64-mingw-ucrt.zip.sha256",
      "extract_dir": "alibi-aarch64-mingw-ucrt"
    }
  },
  "bin": "alibi.exe",
  "checkver": "github",
  "autoupdate": {
    "architecture": {
      "64bit": {
        "url": "https://github.com/example/alibi/releases/download/v$version/alibi-x64-mingw-ucrt.zip",
        "hash": { "url": "$url.sha256" }
      },
      "arm64": {
        "url": "https://github.com/example/alibi/releases/download/v$version/alibi-aarch64-mingw-ucrt.zip",
        "hash": { "url": "$url.sha256" }
      }
    }
  }
}
```
<!-- SPDX-SnippetEnd -->

Replace each `HASH FROM` with the 64 digits at the start of that file. `extract_dir` is the archive's top folder. Scoop makes a command for each program that `bin` lists, and for no other in the app's folder. Leave `arm64` out of both places if you have no archive for it.

Your users add the bucket once, and install the app from it:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```powershell
scoop bucket add example https://github.com/example/scoop-tools
scoop install example/alibi
```
<!-- SPDX-SnippetEnd -->

Scoop needs Git to add a bucket. A user who doesn't have it runs `scoop install git` first.

`checkver` and `autoupdate` are for you: with them, [Scoop's `checkver.ps1`](https://github.com/ScoopInstaller/Scoop/wiki/App-Manifest-Autoupdate) finds a newer release in the repository that `homepage` links to, and writes its version, addresses, and hashes into the manifest. It reads each hash from the `.sha256` file in the release.

## WinGet

[WinGet](https://learn.microsoft.com/windows/package-manager/) comes with Windows, and installs the app from three files that you add to Microsoft's repository, [`microsoft/winget-pkgs`](https://github.com/microsoft/winget-pkgs), with a pull request. Microsoft checks each request, and may refuse it. The files go in a folder named for the publisher, the app, and the version: `manifests/e/Example/Alibi/1.2.3`.

`Example.Alibi.yaml` has the package's name and version:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```yaml
# yaml-language-server: $schema=https://aka.ms/winget-manifest.version.1.12.0.schema.json
PackageIdentifier: Example.Alibi
PackageVersion: 1.2.3
DefaultLocale: en-US
ManifestType: version
ManifestVersion: 1.12.0
```
<!-- SPDX-SnippetEnd -->

`Example.Alibi.locale.en-US.yaml` describes it:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```yaml
# yaml-language-server: $schema=https://aka.ms/winget-manifest.defaultLocale.1.12.0.schema.json
PackageIdentifier: Example.Alibi
PackageVersion: 1.2.3
PackageLocale: en-US
Publisher: Example
PackageName: Alibi
License: MIT
ShortDescription: Checks alibis
ManifestType: defaultLocale
ManifestVersion: 1.12.0
```
<!-- SPDX-SnippetEnd -->

`Example.Alibi.installer.yaml` lists the archives, with the program's path in each:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```yaml
# yaml-language-server: $schema=https://aka.ms/winget-manifest.installer.1.12.0.schema.json
PackageIdentifier: Example.Alibi
PackageVersion: 1.2.3
InstallerType: zip
NestedInstallerType: portable
Installers:
  - Architecture: x64
    InstallerUrl: https://github.com/example/alibi/releases/download/v1.2.3/alibi-x64-mingw-ucrt.zip
    InstallerSha256: HASH FROM alibi-x64-mingw-ucrt.zip.sha256
    NestedInstallerFiles:
      - RelativeFilePath: alibi-x64-mingw-ucrt\alibi.exe
        PortableCommandAlias: alibi
  - Architecture: arm64
    InstallerUrl: https://github.com/example/alibi/releases/download/v1.2.3/alibi-aarch64-mingw-ucrt.zip
    InstallerSha256: HASH FROM alibi-aarch64-mingw-ucrt.zip.sha256
    NestedInstallerFiles:
      - RelativeFilePath: alibi-aarch64-mingw-ucrt\alibi.exe
        PortableCommandAlias: alibi
ManifestType: installer
ManifestVersion: 1.12.0
```
<!-- SPDX-SnippetEnd -->

Replace each `HASH FROM` with the 64 digits at the start of that file. With `NestedInstallerType: portable`, WinGet unpacks the archive and links the program into WinGet's folder on `PATH`, under the name in `PortableCommandAlias`.

Check the files, and install the app from them. WinGet installs from files on your computer once an administrator turns that on:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```powershell
winget validate --manifest manifests\e\Example\Alibi\1.2.3
winget settings --enable LocalManifestFiles
winget install --manifest manifests\e\Example\Alibi\1.2.3
```
<!-- SPDX-SnippetEnd -->

Then open the pull request, as [Microsoft's guide](https://learn.microsoft.com/windows/package-manager/package/repository) shows. Once Microsoft has merged it, your users run:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```powershell
winget install Example.Alibi
```
<!-- SPDX-SnippetEnd -->

Each new version takes another folder of three files, and another pull request.
