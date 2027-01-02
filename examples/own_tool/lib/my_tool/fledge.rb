# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT-0
#++

# lib/my_tool/fledge.rb of a tool that builds apps with Fledge. It needs nothing
# but Ruby's standard library and the system's tar.
require "digest"
require "fileutils"
require "net/http"
require "tmpdir"

# Your tool.
module MyTool
  # The fledge program of one release of Fledge, downloaded once and kept.
  module Fledge
    # The release of Fledge that the tool uses.
    VERSION = "0.37.13"
    # How long a download may wait for the server.
    SECONDS = 60

    # The path of fledge, which is downloaded first when the cache lacks it.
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
      when "linux" then (local.version == "musl") ? "#{local.cpu}-linux-musl" : "#{local.cpu}-linux"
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
