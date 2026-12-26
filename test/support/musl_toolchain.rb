# frozen_string_literal: true

require "digest"
require "fileutils"
require "rubygems/package"
require "yaml"
require "zlib"

# A stand-in for the GCC toolchain for musl that Fledge::LinuxSystemFiles
# takes, for a test that has Fledge fetch it.
module MuslToolchain
  # Writes one for +platform+, which has a libstdc++.a that reads "static",
  # into +folder+, and returns the path of a file there that pins it.
  def self.write(folder, platform)
    FileUtils.mkdir_p(folder)
    archive = File.join(folder, "musl.tar.gz")
    Zlib::GzipWriter.open(archive) do |gzip|
      Gem::Package::TarWriter.new(gzip) { |tar| tar.add_file_simple("#{platform}/lib/libstdc++.a", 0o644, 6) { |file| file.write("static") } }
    end
    build = { "url" => "https://example.com/musl.tar.gz", "sha256" => Digest::SHA256.file(archive).hexdigest, "size" => 86_087_037 }
    pins = File.join(folder, "system_files.yml")
    File.write(pins, { "musl-for-gems" => { "version" => "1", "targets" => { platform.name => build } } }.to_yaml)
    pins
  end
end
