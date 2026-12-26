# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/stand_in_program"
require_relative "../../tasks/sealed_app"
require "digest"
require "stringio"

# What a Mac makes of the apps tasks/sealed_app.rb verifies, with codesign
# in rcodesign's place.
class SealedAppVerifyTest < Minitest::Test
  # Seals as codesign does, or with UNSEALED, leaves the bundle as it was.
  STAND_IN = <<~RUBY
    exit if ARGV == ["--version"]
    exit if UNSEALED
    exit(system("/usr/bin/codesign", "--force", "--sign", "-", ARGV.last) ? 0 : 1)
  RUBY

  def setup
    skip "codesign and open come with macOS" unless RUBY_PLATFORM.include?("darwin")

    @dir = File.realpath(Dir.mktmpdir)
  end

  def teardown
    FileUtils.rm_rf(@dir) if @dir
  end

  def sealed(unsealed:)
    computer = Fledge::Platform.local
    releases = File.join(@dir, "releases")
    top = File.join(@dir, "release", "apple-codesign-9.9.9-here")
    StandInProgram.write(File.join(top, "rcodesign"), "UNSEALED = #{unsealed}\n#{STAND_IN}")
    archive = File.join(releases, "rcodesign-9.9.9.tar.gz")
    FileUtils.mkdir_p(releases)
    Fledge::Archive.pack(top, to: archive)
    build = { "url" => "https://example.com/rcodesign-9.9.9.tar.gz", "sha256" => Digest::SHA256.file(archive).hexdigest, "size" => 1 }
    pins = File.join(@dir, "pins.yml")
    File.write(pins, { "rcodesign" => { "version" => "9.9.9", "hosts" => { Fledge::Rcodesign.build_for(computer) => build } } }.to_yaml)
    app = SealedApp.new(log: StringIO.new)
    app.fetch(File.join(@dir, "folder"), runtimes: Fledge::Runtimes.new(folder: releases), pins:)
    out = File.join(@dir, "#{unsealed ? 'unsealed' : 'sealed'}.tar.gz")
    app.seal(File.join(@dir, "folder"), to: out, pins:)
    out
  end

  def test_an_app_codesign_sealed_is_accepted_and_opens
    SealedApp.verify(sealed(unsealed: false))
  end

  def test_an_unsealed_app_is_refused_and_named
    error = assert_raises(Fledge::Error) { SealedApp.verify(sealed(unsealed: true)) }

    assert_match(/\Aunsealed\.tar\.gz: codesign failed/, error.message)
  end
end
