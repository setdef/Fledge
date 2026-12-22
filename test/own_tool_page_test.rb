# frozen_string_literal: true

require "digest"
require_relative "test_helper"

# The code that docs/how-to/build-apps-from-your-own-tool.md gives a tool
# to get the fledge of a release, run as the page shows it, but for its
# downloads, which come from a folder that stands in for the release.
class OwnToolPageTest < Minitest::Test
  PAGE = File.expand_path("../docs/how-to/build-apps-from-your-own-tool.md", __dir__)

  def setup
    @dir = Dir.mktmpdir
    File.write(File.join(@dir, "fledge.rb"), File.read(PAGE)[/^```ruby\n(.*?)^```$/m, 1])
    @namespace = Module.new
    @namespace.module_eval(File.read(File.join(@dir, "fledge.rb")), File.join(@dir, "fledge.rb"))
    @fledge = @namespace::MyTool::Fledge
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
end
