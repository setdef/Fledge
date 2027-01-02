# Build apps from your own tool

In this guide, a tool of yours that developers install as a gem has Fledge build an app from a project the tool wrote, as a game framework turns a game's folder into an app. The tool pins one release of Fledge, downloads that release's `fledge` app the first time, checks it against the release's `SHA256SUMS`, keeps it in a cache, and runs its `fledge` program. Nothing is compiled to get Fledge: the app holds its Ruby and its gems.

Don't add Fledge to your tool's gemspec or `Gemfile`. An app that builds other apps, on a computer with no Ruby, [carries Fledge another way](build-from-an-app.md).

## Get the `fledge` program

Copy this file into your tool, and change `MyTool` to your module:

[`examples/own_tool/lib/my_tool/fledge.rb`](../../examples/own_tool/lib/my_tool/fledge.rb)

`MyTool::Fledge.program` returns the path of `fledge`, and downloads it first when the cache lacks it. The file needs nothing but Ruby's standard library and the system's `tar`. `VERSION` is the release of Fledge that your tool pins.

Before the code unpacks an archive, it compares the file's SHA-256 with the one in the release's `SHA256SUMS`. Keep that check when you change the rest: your tool runs what it downloads.

## Build the project your tool wrote

Write the project into a folder, with its `main.rb` and a [`fledge.kdl`](../reference/fledge-kdl.md), and, when it needs gems, a `Gemfile` and a `Gemfile.lock` with [checksums](gem-sources.md). Then run `fledge build` on it, and read the paths it prints, as this file does:

[`examples/own_tool/lib/my_tool/build.rb`](../../examples/own_tool/lib/my_tool/build.rb)

`MyTool.build(project, out)` returns the path of the app's archive.

`fledge` says on standard error what it is doing, and why it failed, so your tool doesn't need to. The app is built for the computer the tool runs on, on the Ruby of the release you pin, and `fledge build` downloads that release's runtime the first time. To build for another platform, add `"--target"` and the platform's name to the command: [Build your app for every platform](every-platform.md) says which computers can. A gem with an extension to compile needs a compiler on the computer that builds ([Platforms](../reference/platforms.md)).

## What your tool may rely on

From one release of Fledge to the next, your tool may rely on:

- the command line, as [`fledge.usage.kdl`](../reference/fledge.usage.kdl) specifies it;
- the exit statuses: 0 when `fledge` did what it was asked, 1 when it could not, and 2 for a wrong command line;
- the standard output of a build, which holds only absolute paths, one on a line, the archive's first;
- the release's file names `fledge-PLATFORM.tar.gz`, `fledge-PLATFORM.zip`, and `SHA256SUMS`;
- an app's `tools/fledge/fledge`, or `tools\fledge\fledge.exe` on Windows, when the app sets [`build-tools`](../reference/fledge-kdl.md#build-tools).

Fledge promises nothing of its messages, of `fledge.cfg`, of the rest of an app's `tools` folder, or of its Ruby classes. A release that changes how your tool gets or runs Fledge says so in a **Breaking** entry of [the changelog](../../CHANGELOG.md), with how to move, so read it before you move your pin.
