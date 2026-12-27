# Build apps from your own tool

In this guide, a tool of yours that developers install as a gem has Fledge build an app from a project the tool wrote, as a game framework turns a game's folder into an app. The tool pins one release of Fledge, downloads that release's `fledge` app the first time, checks it against the release's `SHA256SUMS`, keeps it in a cache, and runs its `fledge` program. Nothing is compiled to get Fledge: the app holds its Ruby and its gems.

Don't add Fledge to your tool's gemspec or `Gemfile`. An app that builds apps from itself, on a computer with no Ruby, [carries Fledge another way](build-from-an-app.md#from-inside-an-app-on-a-computer-with-no-ruby).

## Get the `fledge` program

This file needs nothing but Ruby's standard library and the system's `tar`. `MyTool::Fledge.program` returns the path of `fledge`, and downloads it first when the cache lacks it:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
# lib/my_tool/fledge.rb
require "digest"
require "fileutils"
require "net/http"
require "tmpdir"

module MyTool
  # The fledge program of one release of Fledge, downloaded once and kept.
  module Fledge
    VERSION = "0.35.0"
    SECONDS = 60

    def self.program
      folder = File.join(cache, VERSION, "fledge-#{platform}")
      install(folder) unless File.directory?(folder)
      File.join(folder, Gem.win_platform? ? "fledge.exe" : "fledge")
    end

    # The platform's name in the release's file names.
    def self.platform
      local = Gem::Platform.local
      case local.os
      when "darwin" then "#{local.cpu}-darwin"
      when "linux" then local.version == "musl" ? "#{local.cpu}-linux-musl" : "#{local.cpu}-linux"
      else local.to_s
      end
    end

    def self.cache
      base = ENV["XDG_CACHE_HOME"].to_s
      base = File.join(Dir.home, ".cache") if base.empty?
      File.join(base, "my_tool", "fledge")
    end

    # Unpacks beside the folder and renames it into place, so that a
    # download cut short leaves no half of an app to run.
    def self.install(folder)
      archive = "fledge-#{platform}#{Gem.win_platform? ? '.zip' : '.tar.gz'}"
      release = "https://github.com/setdef/Fledge/releases/download/v#{VERSION}"
      FileUtils.mkdir_p(File.dirname(folder))
      Dir.mktmpdir("download", File.dirname(folder)) do |work|
        file = File.join(work, archive)
        sums = File.join(work, "SHA256SUMS")
        download("#{release}/SHA256SUMS", sums)
        download("#{release}/#{archive}", file)
        check(file, sums)
        # Windows' tar reads a .zip. Another tar on PATH may not.
        tar = Gem.win_platform? ? File.join(ENV.fetch("SystemRoot"), "System32", "tar.exe") : "tar"
        system(tar, "-xf", file, "-C", work, exception: true)
        File.rename(File.join(work, "fledge-#{platform}"), folder) unless File.directory?(folder)
      end
    end

    def self.check(file, sums)
      name = File.basename(file)
      expected, = File.foreach(sums).map(&:split).find { |_, listed| listed == name }
      raise "SHA256SUMS of Fledge #{VERSION} lists no #{name}" unless expected
      raise "#{name} isn't the file that Fledge #{VERSION} published" unless Digest::SHA256.file(file).hexdigest == expected
    end

    def self.download(url, to, redirects: 5)
      uri = URI(url)
      raise "#{url} isn't an https address" unless uri.scheme == "https"

      warn "Downloading #{uri.host}#{uri.path}"
      Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: SECONDS, read_timeout: SECONDS) do |http|
        http.request_get(uri) do |response|
          case response
          when Net::HTTPSuccess
            File.open(to, "wb") { |file| response.read_body { |part| file.write(part) } }
          when Net::HTTPRedirection
            raise "#{url} redirects too many times" if redirects.zero?

            download(URI.join(url, response["location"]).to_s, to, redirects: redirects - 1)
          else
            response.value
          end
        end
      end
    end

    private_class_method :cache, :install, :check, :download
  end
end
```
<!-- SPDX-SnippetEnd -->

The check is what makes the download safe to run: keep it when you change the rest.

## Build the project your tool wrote

Write the project into a folder, with its `main.rb` and a [`fledge.kdl`](../reference/fledge-kdl.md), and, when it needs gems, a `Gemfile` and a `Gemfile.lock` with [checksums](gem-sources.md). Then run `fledge build` on it, and read the paths it prints:

<!-- SPDX-SnippetBegin -->
<!--
  SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
  SPDX-License-Identifier: MIT-0
-->
```ruby
# lib/my_tool/build.rb
require_relative "fledge"

module MyTool
  # Builds the app of the project in +project+ into +out+, and returns the
  # archive's path.
  def self.build(project, out)
    command = [Fledge.program, "build", "--out", File.expand_path(out), File.expand_path(project)]
    paths = IO.popen(command, &:readlines)
    raise "fledge build exited with #{Process.last_status.exitstatus}" unless Process.last_status.success?

    paths.first.chomp
  end
end
```
<!-- SPDX-SnippetEnd -->

`fledge` says on standard error what it is doing, and why it failed, so your tool doesn't need to. The app is built for the computer the tool runs on, on the Ruby of the release you pin, and `fledge build` downloads that release's runtime the first time. To build for another platform, add `"--target"` and the platform's name to the command: [Build your app for every platform](every-platform.md) says which computers can. A gem with an extension to compile needs a compiler on the computer that builds ([Platforms](../reference/platforms.md)).

## What your tool may rely on

From one release of Fledge to the next, your tool may rely on:

- the command line, as [`fledge.usage.kdl`](../reference/fledge.usage.kdl) specifies it;
- the exit statuses: 0 when `fledge` did what it was asked, 1 when it could not, and 2 for a wrong command line;
- the standard output of a build, which holds only absolute paths, one on a line, the archive's first;
- the release's file names `fledge-PLATFORM.tar.gz`, `fledge-PLATFORM.zip`, and `SHA256SUMS`;
- an app's `tools/fledge/fledge`, or `tools\fledge\fledge.exe` on Windows, when the app sets [`build-tools`](../reference/fledge-kdl.md#build-tools).

Fledge promises nothing of its messages, of `fledge.cfg`, of the rest of an app's `tools` folder, or of its Ruby classes. A release that changes how your tool gets or runs Fledge says so in a **Breaking** entry of [the changelog](../../CHANGELOG.md), with how to move, so read it before you move your pin.
