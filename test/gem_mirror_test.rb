# frozen_string_literal: true

require_relative "test_helper"
require "fileutils"
require "net/http"
require "tmpdir"

# .github/scripts/gem-mirror.rb, the gem server on the loopback interface
# that test/fixtures/real_gems reaches through Bundler's mirror and login
# settings, run as CI runs it.
class GemMirrorTest < Minitest::Test
  SCRIPT = File.expand_path("../.github/scripts/gem-mirror.rb", __dir__)
  LOGIN = "fledge:mirror-password"

  def setup
    @dir = Dir.mktmpdir("gem-mirror")
    @folder = File.join(@dir, "gems")
    FileUtils.mkdir_p(@folder)
    File.binwrite(File.join(@folder, "relay-1.0.0.gem"), "relay bytes\0")
    File.write(File.join(@dir, "secret.gem"), "outside the folder")
    @log = File.join(@dir, "mirror.log")
    start
  end

  def teardown
    Process.kill(:KILL, @pid)
    Process.wait(@pid)
    @stdout.close
    FileUtils.remove_entry(@dir)
  end

  def test_serves_a_kept_gem_to_a_request_with_the_login
    response = get("/gems/relay-1.0.0.gem", login: true)

    assert_equal ["200", "relay bytes\0"], [response.code, response.body.b.force_encoding("UTF-8")]
    assert_equal "GET /gems/relay-1.0.0.gem 200\n", File.read(@log)
  end

  def test_refuses_a_request_without_the_login
    response = get("/gems/relay-1.0.0.gem", login: false)

    assert_equal "401", response.code
    assert_equal "GET /gems/relay-1.0.0.gem 401\n", File.read(@log)
  end

  def test_has_no_gem_it_does_not_keep_and_forwards_nothing
    assert_equal "404", get("/gems/wisper-2.0.1.gem", login: true).code
    assert_equal "404", get("/versions", login: true).code
    assert_equal "GET /gems/wisper-2.0.1.gem 404\nGET /versions 404\n", File.read(@log)
  end

  def test_serves_only_files_of_its_folder
    assert_equal "404", get("/gems/../secret.gem", login: true).code
    assert_equal "404", get("/gems/%2e%2e/secret.gem", login: true).code
  end

  private def get(path, login:)
    request = Net::HTTP::Get.new(path)
    request.basic_auth(*LOGIN.split(":", 2)) if login
    Net::HTTP.start("127.0.0.1", @port) { |http| http.request(request) }
  end

  # Runs the script on a port the system chooses, and returns when it
  # says it listens, and where. A port the test chose and freed could be
  # taken by another process before the script binds it.
  private def start
    @stdout, child_out = IO.pipe
    @pid = Process.spawn(RbConfig.ruby, SCRIPT, "0", LOGIN, @log, @folder, out: child_out)
    child_out.close
    assert @stdout.wait_readable(30), "the mirror did not say it listens within 30 seconds"
    line = @stdout.gets
    port = line.to_s[/\Amirror listening on 127\.0\.0\.1:(\d+)$/, 1]
    assert port, "the mirror said #{line.inspect}"
    @port = Integer(port)
    refute_equal 0, @port
  end
end
