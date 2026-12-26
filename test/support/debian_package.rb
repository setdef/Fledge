# frozen_string_literal: true

require_relative "stand_in_program"
require "digest"
require "fileutils"
require "yaml"

# A stand-in for the packages of Debian's that Fledge::LinuxSystemFiles
# takes, for a test that has Fledge fetch them.
module DebianPackage
  # A tar compressed by xz, which not every computer that runs the tests
  # has, of two files, ./usr/include/one.h and
  # ./usr/lib/aarch64-linux-gnu/crti.o.
  DATA = <<~BASE64.unpack1("m").freeze
    /Td6WFoAAAFpIt42BMCmAYAYIQEcAAAAAAAAALqbtz/gC/8Anl0AFwvLJ4ny7RuLjJI5UCEra31m
    h85y52FChjDmWCrROZnKmE1XTSjshLlumw+De40P2aTc9inKMw5hMPCJYsYl6//uJSvEB9ZDR2Bc
    tk4VAvQ0OEiUZOMnyt0XZB5LS7Ld7sMhu4ytR6CFHj8A+jhsDvigi5hKwYNCwc59CnvY4fut421g
    RqE43LWubJTHG9q5K4LX5ih1kjsIpneQWeAAAADaAxThAAG+AYAYAACby5khPjANiwIAAAAAAVla
  BASE64

  # A stand-in for llvm-ar, for a package that is DATA alone.
  LLVM_AR = <<~RUBY
    require "fileutils"
    abort "unknown: \#{ARGV.inspect}" unless ARGV.values_at(0, 1, 4) == ["x", "--output", "data.tar.xz"]
    FileUtils.cp(ARGV[3], File.join(ARGV[2], ARGV[4]))
  RUBY

  # Writes a package under each of +names+ into +folder+, and returns the
  # path of a file there that pins them for +platform+.
  def self.write(folder, platform, names: %w[one.deb])
    FileUtils.mkdir_p(folder)
    files = names.map do |name|
      File.binwrite(File.join(folder, name), DATA)
      { "url" => "https://example.com/pool/#{name}", "sha256" => Digest::SHA256.hexdigest(DATA), "size" => 1_500_000 }
    end
    path = File.join(folder, "system_files.yml")
    File.write(path, { "debian-for-gems" => { platform.name => files } }.to_yaml)
    path
  end
end
