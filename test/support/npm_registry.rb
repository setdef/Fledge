# frozen_string_literal: true

require "digest"
require "json"
require "rubygems/package"
require "zlib"
require_relative "loopback_server"

# An npm registry on the loopback interface that serves the packages in the
# tarballs given, so that a package manager installs them as it installs
# published ones, the platform's package by the main one's
# optionalDependencies.
class NpmRegistry
  def initialize(tarballs)
    routes = {}
    @server = LoopbackServer.new(routes)
    tarballs.each { |tarball| add(routes, tarball) }
  end

  def url
    @server.url("/")
  end

  def stop
    @server.stop
  end

  private def add(routes, tarball)
    manifest = manifest_of(tarball)
    name, version = manifest.values_at("name", "version")
    path = "/-/#{File.basename(tarball)}"
    bytes = File.binread(tarball)
    dist = { tarball: @server.url(path), integrity: "sha512-#{Digest::SHA512.base64digest(bytes)}", shasum: Digest::SHA1.hexdigest(bytes) }
    document = JSON.generate(name:, "dist-tags": { latest: version }, versions: { version => manifest.merge("dist" => dist) })
    # A client asks for a scoped package with its slash escaped, or not.
    ["/#{name}", "/#{name.sub('/', '%2f')}", "/#{name.sub('/', '%2F')}"].each { |route| routes[route] = [200, { "Content-Type" => "application/json" }, document] }
    routes[path] = [200, {}, bytes]
  end

  private def manifest_of(tarball)
    Zlib::GzipReader.open(tarball) do |gzip|
      Gem::Package::TarReader.new(gzip) do |tar|
        tar.each { |entry| return JSON.parse(entry.read) if entry.full_name == "package/package.json" }
      end
    end
    raise "#{tarball} holds no package/package.json"
  end
end
