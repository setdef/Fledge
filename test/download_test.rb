# frozen_string_literal: true

require_relative "test_helper"
require "digest"
require "stringio"
require_relative "support/loopback_server"

class DownloadTest < Minitest::Test
  BODY = ("runtime bytes " * 10_000).freeze
  SHA = Digest::SHA256.hexdigest(BODY)

  def setup
    @server = LoopbackServer.new({
      "/file" => [200, {}, BODY],
      "/hop" => [302, { "Location" => "/file" }, ""],
      "/loop" => [302, { "Location" => "/loop" }, ""],
      "/downgrade" => [302, { "Location" => "http://127.0.0.1:1/file" }, ""],
    })
  end

  def teardown
    @server.stop
  end

  # The files in +dir+ but the empty lock files #save keeps beside what
  # it saves.
  def saved(dir)
    Dir.children(dir).reject { |name| name.end_with?(".lock") }
  end

  def test_save_downloads_nothing_when_the_file_is_already_there_with_its_sha256
    Dir.mktmpdir do |dir|
      to = File.join(dir, "runtime.tar.gz")
      File.write(to, BODY)

      assert_equal to, Fledge::Download.save(@server.url("/file"), to:, sha256: SHA)
      assert_empty @server.requests
    end
  end

  def test_save_replaces_a_file_that_is_there_with_another_sha256
    Dir.mktmpdir do |dir|
      to = File.join(dir, "runtime.tar.gz")
      File.write(to, "damaged")

      Fledge::Download.save(@server.url("/file"), to:, sha256: SHA)

      assert_equal BODY, File.read(to)
    end
  end

  def test_save_writes_a_file_whose_sha256_matches
    Dir.mktmpdir do |dir|
      to = File.join(dir, "deep/runtime.tar.gz")

      assert_equal to, Fledge::Download.save(@server.url("/file"), to:, sha256: SHA)
      assert_equal BODY, File.read(to)
      assert_equal ["runtime.tar.gz"], saved(File.dirname(to))
    end
  end

  def test_save_accepts_an_uppercase_pin
    Dir.mktmpdir do |dir|
      Fledge::Download.save(@server.url("/file"), to: File.join(dir, "f"), sha256: SHA.upcase)

      assert_path_exists File.join(dir, "f")
    end
  end

  def test_save_fails_loudly_and_keeps_nothing_on_a_sha256_mismatch
    Dir.mktmpdir do |dir|
      to = File.join(dir, "runtime.tar.gz")
      wrong = "0" * 64

      error = assert_raises(Fledge::Download::Mismatch) { Fledge::Download.save(@server.url("/file"), to:, sha256: wrong) }

      assert_equal "#{@server.url('/file')} has SHA-256 #{SHA}, but #{wrong} was expected. " \
        "The file changed since it was pinned, or the download was damaged; nothing was saved.", error.message
      assert_equal [SHA, wrong], [error.actual, error.expected]
      assert_kind_of Fledge::Error, error
      assert_empty saved(dir)
    end
  end

  def test_save_logs_in_with_the_credentials_it_is_given_and_a_server_that_wants_them_refuses_without
    server = LoopbackServer.new({ "/file" => [200, {}, BODY] }, credentials: "me:p@ss:word")
    Dir.mktmpdir do |dir|
      to = File.join(dir, "f")

      Fledge::Download.save(server.url("/file"), to:, sha256: SHA, credentials: "me:p%40ss:word")

      assert_equal BODY, File.read(to)
      error = assert_raises(Fledge::Download::Refused) { Fledge::Download.save(server.url("/file"), to: File.join(dir, "g"), sha256: SHA) }
      assert_equal 401, error.status
      assert_equal "could not download #{server.url('/file')}: 401 X", error.message
      assert_equal [nil, "Basic #{['me:p@ss:word'].pack('m0')}"], server.authorizations.reverse
    end
  ensure
    server&.stop
  end

  def test_save_raises_missing_with_the_status_of_a_server_that_has_no_such_file
    Dir.mktmpdir do |dir|
      error = assert_raises(Fledge::Download::Missing) { Fledge::Download.save(@server.url("/nothing"), to: File.join(dir, "f"), sha256: SHA) }

      assert_equal 404, error.status
      assert_equal "could not download #{@server.url('/nothing')}: 404 X", error.message
      assert_empty saved(dir)
    end
  end

  # A proxy answers for any host, with the whole URL as the request's
  # path.
  def test_save_connects_through_the_proxy_the_given_environment_names
    url = "http://download.invalid/file"
    proxy = LoopbackServer.new({ url => [200, {}, BODY] })
    Dir.mktmpdir do |dir|
      to = File.join(dir, "f")

      Fledge::Download.save(url, to:, sha256: SHA, waits: [], env: { "http_proxy" => proxy.url("") })

      assert_equal BODY, File.read(to)
      assert_equal [url], proxy.requests
    end
  ensure
    proxy&.stop
  end

  def test_read_connects_through_the_proxy_the_given_environment_names
    url = "http://download.invalid/file"
    proxy = LoopbackServer.new({ url => [200, {}, "sums"] })

    assert_equal "sums", Fledge::Download.read(url, env: { "http_proxy" => proxy.url("") })
  ensure
    proxy&.stop
  end

  def test_a_host_no_proxy_lists_is_reached_directly
    url = @server.url("/file").sub("127.0.0.1", "localhost")
    proxy = LoopbackServer.new({})

    assert_equal BODY, Fledge::Download.read(url, env: { "http_proxy" => proxy.url(""), "no_proxy" => "localhost" })
    assert_empty proxy.requests
  ensure
    proxy&.stop
  end

  def test_a_proxy_that_refuses_connections_fails_the_download_as_unreachable
    Dir.mktmpdir do |dir|
      error = assert_raises(Fledge::Download::Unreachable) do
        Fledge::Download.save("http://download.invalid/file", to: File.join(dir, "f"), sha256: SHA, waits: [], env: { "http_proxy" => "http://127.0.0.1:1" })
      end

      assert_includes error.message, "could not download http://download.invalid/file"
    end
  end

  def test_credentials_go_only_to_the_host_that_asked_for_them
    other = LoopbackServer.new({ "/file" => [200, {}, BODY] })
    server = LoopbackServer.new({ "/away" => [302, { "Location" => "http://localhost:#{other.url('/').split(':').last.delete('/')}/file" }, ""] })
    Dir.mktmpdir do |dir|
      Fledge::Download.save(server.url("/away"), to: File.join(dir, "f"), sha256: SHA, credentials: "me:secret")
    end

    assert_equal ["Basic #{['me:secret'].pack('m0')}"], server.authorizations
    assert_equal [nil], other.authorizations
  ensure
    server&.stop
    other&.stop
  end

  def test_redirects_are_followed
    assert_equal BODY, Fledge::Download.read(@server.url("/hop"))
    assert_equal ["/hop", "/file"], @server.requests
  end

  # A read asks again as #save does, when it is given waits, and only
  # for what a moment may cure.
  def test_a_read_that_fails_for_a_moment_is_asked_again_when_given_waits
    answers = [[503, {}, "down"], [200, {}, "sums"]]
    server = LoopbackServer.new("/sums" => -> { answers.shift }, "/gone" => [404, {}, ""])
    log = StringIO.new

    assert_equal "sums", Fledge::Download.read(server.url("/sums"), waits: [0], log:)
    assert_equal "could not download #{server.url('/sums')}: 503 X; trying again in 0 seconds (2 of 2)\n", log.string
    assert_raises(Fledge::Download::Missing) { Fledge::Download.read(server.url("/gone"), waits: [0]) }
    assert_equal ["/sums", "/sums", "/gone"], server.requests
  ensure
    server&.stop
  end

  def test_redirect_loops_end
    error = assert_raises(Fledge::Error) { Fledge::Download.read(@server.url("/loop")) }

    assert_match(/redirected more than 5 times/, error.message)
    assert_equal 6, @server.requests.size
  end

  # RFC 7725: a server withholds a file for legal reasons with 451.
  def test_a_file_withheld_for_legal_reasons_is_missing_too
    Dir.mktmpdir do |dir|
      server = LoopbackServer.new("/withheld" => [451, {}, "legal"])
      error = assert_raises(Fledge::Download::Missing) { Fledge::Download.save(server.url("/withheld"), to: File.join(dir, "f"), sha256: SHA) }

      assert_equal [451, "could not download #{server.url('/withheld')}: 451 X"], [error.status, error.message]
      assert_equal 1, server.requests.size
    ensure
      server&.stop
    end
  end

  def test_a_missing_file_is_an_error
    Dir.mktmpdir do |dir|
      error = assert_raises(Fledge::Error) { Fledge::Download.save(@server.url("/nope"), to: File.join(dir, "f"), sha256: SHA) }

      assert_equal "could not download #{@server.url('/nope')}: 404 X", error.message
      assert_empty saved(dir)
    end
  end

  def test_an_unreachable_server_is_an_error
    error = assert_raises(Fledge::Error) { Fledge::Download.read("http://127.0.0.1:1/file") }

    assert_match(%r{\Acould not download http://127.0.0.1:1/file: }, error.message)
  end

  # A host that fails for a moment: 408, 429, a 5xx, or a connection that breaks
  # off, is asked again after each of the waits, and what it then sends
  # is still checked against the pin.
  def test_a_server_that_fails_for_a_moment_is_asked_again_and_the_file_checked
    answers = [[503, {}, "down"], [429, {}, ""], [200, {}, BODY]]
    server = LoopbackServer.new({ "/file" => -> { answers.shift } })
    log = StringIO.new
    Dir.mktmpdir do |dir|
      to = File.join(dir, "runtime.tar.gz")

      assert_equal to, Fledge::Download.save(server.url("/file"), to:, sha256: SHA, waits: [0, 0, 0], log:)
      assert_equal BODY, File.read(to)
      assert_equal %w[/file] * 3, server.requests
      assert_equal "could not download #{server.url('/file')}: 503 X; trying again in 0 seconds (2 of 4)\n" \
        "could not download #{server.url('/file')}: 429 X; trying again in 0 seconds (3 of 4)\n", log.string
      assert_equal ["runtime.tar.gz"], saved(dir)
    end
  ensure
    server&.stop
  end

  # A download that moves fewer than 10 kB a second over 30 seconds has
  # stalled, as the clock it is given tells.
  def test_a_download_slower_than_ten_kilobytes_a_second_for_thirty_seconds_has_stalled
    server = LoopbackServer.new({ "/file" => [200, {}, BODY] })
    times = [0.0]
    Dir.mktmpdir do |dir|
      error = assert_raises(Fledge::Download::Stalled) do
        Fledge::Download.save(server.url("/file"), to: File.join(dir, "f"), sha256: SHA, waits: [], clock: -> { times.shift || 31.0 })
      end

      assert_equal "could not download #{server.url('/file')}: less than 10000 bytes a second for 30 seconds", error.message
    end
  ensure
    server&.stop
  end

  # Four tries in all, as Bundler makes by default, each wait twice the
  # one before.
  def test_a_server_that_keeps_failing_for_a_moment_is_asked_again_after_two_four_and_eight_seconds
    answers = [[503, {}, ""], [503, {}, ""], [503, {}, ""], [200, {}, BODY]]
    server = LoopbackServer.new({ "/file" => -> { answers.shift } })
    slept = []
    Dir.mktmpdir do |dir|
      Fledge::Download.save(server.url("/file"), to: File.join(dir, "f"), sha256: SHA, sleeper: slept.method(:push))

      assert_equal [2, 4, 8], slept
      assert_equal %w[/file] * 4, server.requests
    end
  ensure
    server&.stop
  end

  # A body cut short, which Net::HTTP reads as the end of the file before
  # its Content-Length: the bytes already written are thrown away, not
  # added to.
  def test_a_connection_that_breaks_off_is_tried_again_from_the_start
    answers = [[200, { "Content-Length" => BODY.bytesize.to_s }, BODY[0, 1000]], [200, {}, BODY]]
    server = LoopbackServer.new({ "/file" => -> { answers.shift } })
    Dir.mktmpdir do |dir|
      to = File.join(dir, "f")

      Fledge::Download.save(server.url("/file"), to:, sha256: SHA, waits: [0])

      assert_equal BODY, File.read(to)
      assert_equal 2, server.requests.size
    end
  ensure
    server&.stop
  end

  # A body that arrives a few bytes at a time, as a connection to a CDN
  # that has all but stopped sends it, which no single read's timeout
  # catches: slower than the pace allows over its window, it is given up
  # and tried again, as curl's --speed-limit and --speed-time, and
  # Cargo's http.low-speed-limit, give one up.
  def test_a_download_that_trickles_is_given_up_and_tried_again
    trickle = -> (client) { client.write(BODY[0, 1000]) }
    answers = [[200, { "Content-Length" => BODY.bytesize.to_s }, trickle], [200, {}, BODY]]
    server = LoopbackServer.new({ "/file" => -> { answers.shift } })
    log = StringIO.new
    # The window has passed by the first try's first bytes, and no more
    # time passes after them.
    times = [0.0]
    Dir.mktmpdir do |dir|
      to = File.join(dir, "f")
      pace = Fledge::Download::Pace.new(bytes: 100_000, seconds: 30, report: 60)

      Fledge::Download.save(server.url("/file"), to:, sha256: SHA, waits: [0], log:, pace:, clock: -> { times.shift || 31.0 })

      assert_equal BODY, File.read(to)
      assert_equal 2, server.requests.size
      assert_equal "could not download #{server.url('/file')}: less than 100000 bytes a second for 30 seconds; " \
        "trying again in 0 seconds (2 of 2)\n", log.string
    end
  ensure
    server&.stop
  end

  # A body that stops altogether: the window is the longest any one read
  # may wait, too. Every try meets the same stop, so that a busy
  # computer, which may not answer a try within the window at all, gives
  # the same result.
  def test_a_download_that_stops_is_given_up_within_its_window_and_tried_again
    stop = -> (client) { client.write(BODY[0, 1000]) && sleep(60) }
    server = LoopbackServer.new({ "/file" => [200, { "Content-Length" => BODY.bytesize.to_s }, stop] })
    log = StringIO.new
    Dir.mktmpdir do |dir|
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      error = assert_raises(Fledge::Download::Unreachable) do
        Fledge::Download.save(server.url("/file"), to: File.join(dir, "f"), sha256: SHA, waits: [0], log:,
          pace: Fledge::Download::Pace.new(bytes: 1, seconds: 0.3, report: 60))
      end

      assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 30
      assert_match(/Net::ReadTimeout/, error.message)
      assert_equal "#{error.message}; trying again in 0 seconds (2 of 2)\n".sub(/#<[^>]*>/, ""), log.string.sub(/#<[^>]*>/, "")
      assert_empty saved(dir)
    end
  ensure
    server&.stop
  end

  # The clock, not the computer's speed, says that the window passed
  # between one read and the next.
  def test_a_download_that_never_gets_faster_fails_with_the_pace_it_missed
    trickle = -> (client) { client.write("x") }
    server = LoopbackServer.new({ "/file" => [200, { "Content-Length" => BODY.bytesize.to_s }, trickle] })
    times = 0.0.step(by: 31.0)
    Dir.mktmpdir do |dir|
      pace = Fledge::Download::Pace.new(bytes: 100_000, seconds: 30, report: 60)
      error = assert_raises(Fledge::Download::Unreachable) do
        Fledge::Download.save(server.url("/file"), to: File.join(dir, "f"), sha256: SHA, waits: [0], pace:, clock: -> { times.next })
      end

      assert_equal "could not download #{server.url('/file')}: less than 100000 bytes a second for 30 seconds", error.message
      assert_equal 2, server.requests.size
      assert_empty saved(dir)
    end
  ensure
    server&.stop
  end

  # A download that takes longer than the pace's report says on the log
  # how far it got, so a person or a CI log sees it move. A second passes
  # on the clock each time it is asked.
  def test_a_long_download_reports_its_progress_on_the_log
    server = LoopbackServer.new({ "/runtime.tar.gz" => [200, {}, BODY] })
    log = StringIO.new
    times = 0.0.step(by: 1.0)
    Dir.mktmpdir do |dir|
      pace = Fledge::Download::Pace.new(bytes: 1, seconds: 30, report: 0.1)
      Fledge::Download.save(server.url("/runtime.tar.gz"), to: File.join(dir, "f"), sha256: SHA, log:, pace:, clock: -> { times.next })

      lines = log.string.lines(chomp: true)
      refute_empty lines
      lines.each { |line| assert_match(%r{\Aruntime\.tar\.gz: \d+\.\d MB of 0\.1 MB \(\d+%\), \d+\.\d MB/s\z}, line) }
    end
  ensure
    server&.stop
  end

  def test_a_download_reports_progress_without_a_length_too
    server = LoopbackServer.new({ "/f" => [200, {}, -> (client) { client.write(BODY) }] })
    log = StringIO.new
    times = 0.0.step(by: 1.0)
    Dir.mktmpdir do |dir|
      Fledge::Download.save(server.url("/f"), to: File.join(dir, "f"), sha256: SHA, log:, clock: -> { times.next },
        pace: Fledge::Download::Pace.new(bytes: 1, seconds: 30, report: 0.1))
    end

    refute_empty log.string
    log.string.lines(chomp: true).each { |line| assert_match(%r{\Af: \d+\.\d MB, \d+\.\d MB/s\z}, line) }
  ensure
    server&.stop
  end

  def test_a_server_still_failing_after_every_wait_fails_with_its_last_answer
    server = LoopbackServer.new({ "/file" => [502, {}, ""] })
    Dir.mktmpdir do |dir|
      error = assert_raises(Fledge::Download::Unavailable) do
        Fledge::Download.save(server.url("/file"), to: File.join(dir, "f"), sha256: SHA, waits: [0, 0])
      end

      assert_equal "could not download #{server.url('/file')}: 502 X", error.message
      assert_equal 3, server.requests.size
      assert_empty saved(dir)
    end
  ensure
    server&.stop
  end

  def test_an_unreachable_server_is_tried_again_and_then_fails
    Dir.mktmpdir do |dir|
      log = StringIO.new
      error = assert_raises(Fledge::Download::Unreachable) do
        Fledge::Download.save("http://127.0.0.1:1/file", to: File.join(dir, "f"), sha256: SHA, waits: [0], log:)
      end

      assert_match(%r{\Acould not download http://127.0.0.1:1/file: }, error.message)
      assert_equal 1, log.string.lines.size
      assert_empty saved(dir)
    end
  end

  # A missing file, a refusal, another 4xx, and a file whose SHA-256 is
  # not the pin's would answer the same a moment later.
  def test_a_permanent_failure_is_not_tried_again
    server = LoopbackServer.new({
      "/gone" => [404, {}, ""],
      "/denied" => [403, {}, ""],
      "/bad" => [400, {}, ""],
      "/changed" => [200, {}, "#{BODY}, changed"],
    })
    log = StringIO.new
    Dir.mktmpdir do |dir|
      %w[/gone /denied /bad /changed].each do |path|
        assert_raises(Fledge::Error) { Fledge::Download.save(server.url(path), to: File.join(dir, "f"), sha256: SHA, waits: [0, 0], log:) }
      end

      assert_equal %w[/gone /denied /bad /changed], server.requests
      assert_empty log.string
      assert_empty saved(dir)
    end
  ensure
    server&.stop
  end

  def test_only_http_and_https_are_downloaded
    error = assert_raises(Fledge::Error) { Fledge::Download.read("file:///etc/passwd") }

    assert_equal "file:///etc/passwd is not an http or https URL", error.message
  end
end
