# frozen_string_literal: true

require "digest"
require "rubygems/package"
require_relative "loopback_server"

# A gem server on the loopback interface that has the .gem files it is
# given, as RubyGems.org serves them to gem install and Bundler: the
# compact index, and each file.
class GemServer
  def initialize(paths)
    gems = paths.map { |path| [path, Gem::Package.new(path).spec] }
    routes = paths.to_h { |path| ["/gems/#{File.basename(path)}", file(File.binread(path))] }
    infos = gems.group_by { |_, spec| spec.name }.transform_values { |of_name| "---\n#{of_name.map { |path, spec| info(path, spec) }.join}" }
    versions = gems.group_by { |_, spec| spec.name }.map do |name, of_name|
      "#{name} #{of_name.map { |_, spec| number(spec) }.join(',')} #{Digest::MD5.hexdigest(infos.fetch(name))}\n"
    end
    infos.each { |name, text| routes["/info/#{name}"] = file(text) }
    @server = LoopbackServer.new(routes.merge("/versions" => file("created_at: 2026-01-01T00:00:00Z\n---\n#{versions.join}"), "/" => file("")))
  end

  def url = @server.url("/")

  def stop = @server.stop

  private def file(bytes) = [200, { "ETag" => "\"#{Digest::MD5.hexdigest(bytes)}\"" }, bytes]

  private def number(spec) = (spec.platform == "ruby") ? spec.version.to_s : "#{spec.version}-#{spec.original_platform}"

  # A gem's line of its /info, for a gem that depends on none.
  private def info(path, spec)
    required = spec.required_rubygems_version
    "#{number(spec)} |checksum:#{Digest::SHA256.file(path).hexdigest}#{",rubygems:#{required.as_list.join('&')}" unless required.none?}\n"
  end
end
