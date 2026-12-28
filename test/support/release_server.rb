# frozen_string_literal: true

require "digest"
require_relative "loopback_server"

# A stand-in for the releases of a repository on GitHub, on the loopback
# interface: the newest one's address redirects to its tag, and to the list
# of releases while there is none, and each file's to where the file is, as
# GitHub's do. The repository's name can be in any capitals, as there.
# +server+ is the LoopbackServer, whose +requests+ tell what was asked of it.
class ReleaseServer
  attr_reader :server

  REPOSITORY = "/example/greet/releases"

  # The routes of a LoopbackServer, whose repository's name is one in any
  # capitals.
  class Routes < Hash
    def fetch(path, &) = super(path.sub(/\A#{REPOSITORY}/i, REPOSITORY), &)
  end

  def initialize(tls: nil)
    @routes = Routes.new
    @server = LoopbackServer.new(@routes, tls:)
    @routes[REPOSITORY] = [200, {}, "<html></html>"]
    @routes["#{REPOSITORY}/latest"] = [302, { "Location" => releases }, ""]
  end

  def stop = @server.stop

  # The address of the releases, which the scripts install from.
  def releases = @server.url(REPOSITORY)

  # What was asked for, less the redirects' second halves.
  def requests = @server.requests.reject { |path| path.start_with?("/files/") }

  # Takes the release +tag+ away, with its files.
  def withdraw(tag)
    @routes.delete_if { |path, _| path.include?("/#{tag}") }
  end

  # Publishes the archive at +path+ as the newest release, tagged +tag+, with
  # its checksum.
  def publish(tag, path)
    file(tag, File.basename(path), File.binread(path))
    file(tag, "#{File.basename(path)}.sha256", "#{Digest::SHA256.file(path).hexdigest}  #{File.basename(path)}\n")
    newest(tag)
  end

  def newest(tag)
    @routes["#{REPOSITORY}/latest"] = [302, { "Location" => "#{releases}/tag/#{tag}" }, ""]
    @routes["#{REPOSITORY}/tag/#{tag}"] = [200, {}, "<html></html>"]
  end

  # Has the release +tag+ answer for the file +name+ with +bytes+, or with a
  # whole +answer+ of LoopbackServer's.
  def file(tag, name, bytes = nil, answer: [200, { "Content-Type" => "application/octet-stream" }, bytes])
    @routes["#{REPOSITORY}/download/#{tag}/#{name}"] = [302, { "Location" => @server.url("/files/#{tag}/#{name}") }, ""]
    @routes["/files/#{tag}/#{name}"] = answer
  end
end
