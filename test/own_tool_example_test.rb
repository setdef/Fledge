# frozen_string_literal: true

require "digest"
require_relative "test_helper"

# examples/own_tool, the code with which a tool gets the fledge of a release
# and builds an app, but for its downloads, which come from a folder that stands
# in for the release.
class OwnToolExampleTest < Minitest::Test
  LIB = File.expand_path("../examples/own_tool/lib/my_tool", __dir__)

  def setup
    @dir = Dir.mktmpdir
    namespace = Module.new
    %w[fledge.rb build.rb].each { |file| load(File.join(LIB, file), namespace) }
    @tool = namespace::MyTool
    @fledge = @tool::Fledge
    @cache = ENV.fetch("XDG_CACHE_HOME", nil)
    ENV["XDG_CACHE_HOME"] = File.join(@dir, "cache")
  end

  def teardown
    ENV["XDG_CACHE_HOME"] = @cache
    FileUtils.rm_rf(@dir)
  end

  # A release in a folder: this platform's archive, whose fledge is a
  # file, and SHA256SUMS, which lists +digest+ for it.
  def release(digest: nil)
    name = "fledge-#{@fledge.platform}"
    app = File.join(@dir, name)
    FileUtils.mkdir_p(app)
    File.write(File.join(app, Gem.win_platform? ? "fledge.exe" : "fledge"), "the program")
    folder = File.join(@dir, "release")
    FileUtils.mkdir_p(folder)
    archive = File.join(folder, "#{name}#{Gem.win_platform? ? '.zip' : '.tar.gz'}")
    Fledge::Archive.pack(app, to: archive)
    File.write(File.join(folder, "SHA256SUMS"), "#{digest || Digest::SHA256.file(archive).hexdigest}  #{File.basename(archive)}\n")
    asked = @asked = []
    @fledge.define_singleton_method(:download) do |url, to|
      asked << url
      FileUtils.cp(File.join(folder, File.basename(url)), to)
    end
  end

  def test_the_platform_is_fledges_name_for_this_computer
    assert_equal Fledge::Platform.local.name, @fledge.platform
  end

  def test_the_program_is_downloaded_once_and_kept
    release

    first = @fledge.program

    assert_equal "the program", File.read(first)
    assert_equal first, @fledge.program
    assert_equal 2, @asked.size
    assert(@asked.all? { |url| url.start_with?("https://github.com/setdef/Fledge/releases/download/v#{Fledge::VERSION}/") })
  end

  def test_an_archive_other_than_the_one_listed_is_never_unpacked
    release(digest: "0" * 64)

    error = assert_raises(RuntimeError) { @fledge.program }

    assert_match(/isn't the file that Fledge/, error.message)
    assert_empty Dir.glob("**/fledge-*", base: File.join(@dir, "cache"))
  end

  def test_a_build_gives_the_path_of_the_archive
    assert_equal "/games/Rocket.tar.gz", build_with("puts '/games/Rocket.tar.gz', '/games/Rocket.dmg'")
  end

  def test_a_build_that_fails_is_an_error
    error = assert_raises(RuntimeError) { build_with("exit 1") }

    assert_equal "fledge build exited with 1", error.message
  end

  # What the tool answers when its fledge does what +script+ does: Ruby, which
  # takes the word build for the script of that name.
  private def build_with(script)
    @fledge.define_singleton_method(:program) { Gem.ruby }
    File.write(File.join(@dir, "build"), script)
    Dir.chdir(@dir) { @tool.build("game", "games") }
  end
end
