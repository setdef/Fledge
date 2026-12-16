#!/usr/bin/env ruby
# frozen_string_literal: true

# A credentialed gem server on the loopback interface, for the job that
# builds test/fixtures/real_gems: Bundler's own mirror setting
# (BUNDLE_MIRROR__HTTPS://GEMS__FLEDGE__INVALID/) points the fixture's Bundler
# and Fledge at it, and its login setting (BUNDLE_127__0__0__1) gives them
# the password it asks for. It answers 401 to a request without that HTTP
# Basic login, serves a .gem file of FOLDER to a GET of /gems/NAME.gem,
# answers 404 to any other request, and appends a line to its log for each
# request it served, so the job can check that the gems came through it.
# It forwards nothing: the gems are written for the tests, and the fixture
# keeps their files.
#
#   gem-mirror.rb PORT USER:PASSWORD LOG FOLDER
#
# With PORT 0, the system chooses a free port, and the line that says the
# server listens gives it.

require "socket"

port, login, log, folder = ARGV.fetch(0), ARGV.fetch(1), ARGV.fetch(2), ARGV.fetch(3)
expected = "Basic #{[login].pack("m0")}"
server = TCPServer.new("127.0.0.1", Integer(port))
$stdout.sync = true
puts "mirror listening on 127.0.0.1:#{server.addr[1]}"

# An HTTP/1.1 response with +status+, +headers+, and +body+.
def reply(status, body = "", headers = {})
  headers = { "Content-Length" => body.bytesize.to_s, "Connection" => "close" }.merge(headers)
  "HTTP/1.1 #{status}\r\n#{headers.map { |name, value| "#{name}: #{value}\r\n" }.join}\r\n#{body}"
end

loop do
  Thread.start(server.accept) do |client|
    request = client.gets.to_s
    authorization = nil
    while (line = client.gets.to_s.chomp) && !line.empty?
      authorization = line.split(": ", 2).last if line.downcase.start_with?("authorization:")
    end
    verb, path = request.split
    gem = path.to_s[%r{\A/gems/([\w.-]+\.gem)\z}, 1]
    file = gem && File.join(folder, gem)
    if authorization != expected
      status = "401 Unauthorized"
      answer = reply(status, "", "WWW-Authenticate" => "Basic realm=\"mirror\"")
    elsif file && File.file?(file)
      status = "200 OK"
      answer = reply(status, File.binread(file), "Content-Type" => "application/octet-stream")
    else
      status = "404 Not Found"
      answer = reply(status)
    end
    File.write(log, "#{verb} #{path} #{status.to_i}\n", mode: "a")
    client.write(answer)
  rescue StandardError => e
    warn "mirror: #{e.class}: #{e.message}"
  ensure
    client.close
  end
end
