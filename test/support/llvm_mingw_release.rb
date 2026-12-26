# frozen_string_literal: true

require_relative "stand_in_program"
require "digest"
require "fileutils"
require "tmpdir"
require "yaml"

# A stand-in for a release of llvm-mingw, named 1, for a test that has
# Fledge fetch and unpack one.
module LlvmMingwRelease
  # Packs into +folder+ a release for +computer+ (a Fledge::Platform), whose
  # +programs+ (Ruby source by name) run in place of its own, with an empty
  # file at each path of +files+, and returns the path of a file there that
  # pins it.
  def self.write(folder, computer, programs:, files: [])
    FileUtils.mkdir_p(folder)
    archive = File.join(folder, "llvm-mingw-1.tar.gz")
    Dir.mktmpdir do |dir|
      top = File.join(dir, "llvm-mingw-1-here")
      programs.each { |name, source| StandInProgram.write(File.join(top, "bin", computer.executable(name)), source) }
      files.each do |path|
        FileUtils.mkdir_p(File.dirname(File.join(top, path)))
        FileUtils.touch(File.join(top, path))
      end
      Fledge::Archive.pack(top, to: archive)
    end
    build = { "url" => "https://example.com/llvm-mingw-1.tar.gz", "sha256" => Digest::SHA256.file(archive).hexdigest, "size" => 84_086_044 }
    pins = File.join(folder, "pins.yml")
    File.write(pins, { "llvm-mingw-for-gems" => { "version" => "1", "hosts" => { computer.name => build } } }.to_yaml)
    pins
  end
end
