# frozen_string_literal: true

require_relative "../test_helper"
require "json"
require "open3"

# A built Mac app whose program starts AppKit's run loop, opened with a
# document as Finder's double-click on one opens it (open -a APP FILE).
# Launch Services hands the app the document in an Apple event, which
# the launcher takes before Ruby starts and gives the program in ARGV
# (runtime/launcher/documents.c). AppKit must still finish launching, and
# must not hand its delegate that document too; it hands the delegate the
# paths of files ARGV names, as under ruby main.rb, so the report's own
# path comes to the delegate as well. test/fixtures/appkit_document
# reaches AppKit through Fiddle, which every runtime carries, and nothing
# else.
#
# It needs a Mac with a window server, as a person's session or a CI
# runner's has, and the runtime that BuiltAppTest needs
# (FLEDGE_RUNTIME_DIR, or tmp/runtime).
class AppKitDocumentTest < Minitest::Test
  FIXTURE = File.expand_path("../fixtures/appkit_document", __dir__)
  EXE = File.expand_path("../../exe/fledge", __dir__)
  LIB = File.expand_path("../../lib", __dir__)
  NAME = "AppKit Document"
  # How long the app may take from open to its end: the launcher waits
  # up to 15 seconds for Launch Services' event, and a loaded computer
  # is slow to start an app.
  SECONDS = 90

  def setup
    skip "only a Mac app takes its documents from Launch Services" unless RUBY_PLATFORM.include?("darwin")
    @platform = Fledge::Platform.local
    @runtimes = ENV.fetch("FLEDGE_RUNTIME_DIR", File.expand_path("../../tmp/runtime", __dir__))
    return if File.file?(File.join(@runtimes, Fledge::Runtimes.file_name(@platform)))

    message = "no #{Fledge::Runtimes.file_name(@platform)} in #{@runtimes}; run bundle exec rake runtime"
    flunk message if ENV["FLEDGE_REQUIRE_RUNTIME"]
    skip message
  end

  def test_a_program_that_runs_appkit_sees_the_document_it_was_opened_with_and_ends
    Dir.mktmpdir do |dir|
      bundle = build(dir)
      document = File.join(dir, "Geöffnet.appkitdocument")
      File.write(document, "")
      report = File.join(dir, "report.json")

      seen = opened(bundle, document, report)

      assert seen["launched"], "AppKit did not finish launching"
      assert_equal [File.realpath(document)], seen["documents"].map { |path| File.realpath(path) },
        "the program was not given the document in ARGV"
      refute_includes seen["appkit documents"].map { |path| File.realpath(path) }, File.realpath(document),
        "AppKit handed its delegate the document the launcher took"
    end
  end

  # The bundle fledge build writes for the fixture, in +dir+.
  def build(dir)
    out_dir = File.join(dir, "dist")
    _, err, status = Open3.capture3({ "FLEDGE_RUNTIME_DIR" => @runtimes }, RbConfig.ruby, "-I", LIB, EXE, "build", "-o", out_dir, FIXTURE)
    assert_predicate status, :success?, err
    File.join(out_dir, "#{NAME}-#{@platform}", "#{NAME}.app")
  end

  # What the program wrote to +report+ once AppKit's run loop returned
  # and it ended, opened through Launch Services with +document+ and given
  # +report+ as its argument.
  # A program that has not ended within SECONDS is killed, with
  # SIGKILL, since Ruby handles no other signal while AppKit's run loop
  # holds its thread.
  def opened(bundle, document, report)
    output = "#{report}.out"
    program_output = "#{report}.program"
    open = Process.spawn("open", "-n", "-W", "--stdout", program_output, "--stderr", program_output, "-a", bundle, document,
      "--args", report, out: output, err: output)
    deadline = Time.now + SECONDS
    sleep 0.1 until (done = Process.wait2(open, Process::WNOHANG)) || Time.now > deadline
    stop(open, report) unless done
    assert_predicate done.last, :success?, File.read(output)
    seen = JSON.parse(File.read(report))
    assert seen.key?("documents"), "the program ended before AppKit's run loop returned: #{File.read(program_output)}"
    seen
  end

  # Ends +open+ and the program it started, which wrote its process ID
  # to +report+ first, and fails.
  def stop(open, report)
    started = File.file?(report) && JSON.parse(File.read(report))["pid"]
    Process.kill("KILL", started) if started
    Process.kill("KILL", open)
    Process.wait(open)
    flunk(started ? "the program ran AppKit for #{SECONDS} seconds without ending" : "the program did not start in #{SECONDS} seconds")
  end
end
