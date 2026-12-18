# frozen_string_literal: true

require "open3"
require "stringio"
require "tmpdir"
require_relative "test_helper"
require_relative "../tasks/ruby_spec"

# How the ruby/spec comparison reads MSpec's reports and compares a
# built app's with stock Ruby's. CI's legs run the comparison
# itself (tasks/ruby_spec.rb) on real runtimes.
class RubySpecTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  # What mspec-run's default formatter prints, with an error whose
  # description follows "An exception occurred during:", a spec file
  # that failed to load, which MSpec names on that line itself, and
  # Windows' line endings.
  OUTPUT = <<~OUT.gsub("\n", "\r\n")
    ruby 4.0.9 (2026-10-23 revision 3e93b23afc) +PRISM [x86_64-linux]
    ..F.E

    1)
    Encoding.locale_charmap when setting LC_ALL=C returns a value based on the LC_ALL environment variable FAILED
    Expected "UTF-8" == "US-ASCII"
    to be truthy but was false
    /work/spec/core/encoding/locale_charmap_spec.rb:30:in 'block (4 levels) in <top (required)>'

    2)
    An exception occurred during: before :each
    mkmf can be required with --enable-frozen-string-literal ERROR
    RuntimeError: boom

    3)
    An exception occurred during: loading D:/work/reference/ruby_spec/spec/core/zlib/adler32_spec.rb ERROR
    LoadError: 126: The specified module could not be found.   - D:/ruby/lib/ruby/4.1.0+6/x64-mingw-ucrt/zlib.so

    Finished in 1.234 seconds

    3 files, 5 examples, 7 expectations, 1 failure, 2 errors, 0 tagged
  OUT

  # Each charmap is what Ruby's Encoding.locale_charmap is under that
  # LANG: glibc reads a locale it lacks as C, ANSI_X3.4-1968, and macOS
  # reads it as US-ASCII.
  GLIBC_WITH_EN_US = { "en_US.UTF-8" => "UTF-8", "C.UTF-8" => "UTF-8", "C.utf8" => "UTF-8", "UTF-8" => "ANSI_X3.4-1968" }.freeze
  STOCK_UBUNTU = GLIBC_WITH_EN_US.merge("en_US.UTF-8" => "ANSI_X3.4-1968").freeze

  # A desktop's run takes the first UTF-8 locale the computer has, and
  # on a stock Ubuntu, which has only C and C.UTF-8, C.UTF-8 rather than
  # the C locale.
  def test_a_desktop_run_takes_the_first_utf8_locale_the_computer_has
    assert_equal "en_US.UTF-8", RubySpec.utf8_locale(&GLIBC_WITH_EN_US.method(:fetch))
    assert_equal "C.UTF-8", RubySpec.utf8_locale(&STOCK_UBUNTU.method(:fetch))
    assert_equal "C.utf8", RubySpec.utf8_locale { |name| (name == "C.utf8") ? "utf-8" : "US-ASCII" }
  end

  # With no UTF-8 locale at all, the run stops and says what is missing.
  def test_a_desktop_run_stops_on_a_computer_with_no_utf8_locale
    error = assert_raises(RuntimeError) { RubySpec.utf8_locale { "ANSI_X3.4-1968" } }

    assert_includes error.message, "LANG=en_US.UTF-8, C.UTF-8, C.utf8, UTF-8"
  end

  def test_a_report_lists_each_failure_and_error_and_its_totals
    result = RubySpec::Results.read("core", OUTPUT)

    assert_equal [
      "core: Encoding.locale_charmap when setting LC_ALL=C returns a value based on the LC_ALL environment variable",
      "core: mkmf can be required with --enable-frozen-string-literal",
      "core: loading core/zlib/adler32_spec.rb",
    ], result.failures.keys
    assert_includes result.failures.values.first, "Expected \"UTF-8\" == \"US-ASCII\""
    assert_equal "3 files, 5 examples, 7 expectations, 1 failure, 2 errors, 0 tagged", result.totals
  end

  # Stock Ruby loads ruby/spec from one folder and the app from another,
  # so a file that fails to load is named by its path inside ruby/spec,
  # and the same failure on both sides is no difference.
  def test_a_spec_file_that_fails_to_load_is_named_by_its_path_inside_ruby_spec
    app = OUTPUT.sub("D:/work/reference/ruby_spec/spec/", "C:/Users/a/App/app/spec/")
    name = "core: loading core/zlib/adler32_spec.rb"

    assert_includes RubySpec::Results.read("core", app).failures.keys, name
    assert_includes RubySpec::Results.read("core", OUTPUT).failures.fetch(name), "LoadError: 126"
  end

  # An error in a before :all hook, or in a describe's own body, has no
  # example, so MSpec prints one line with ERROR at its end, then the
  # message, as iOS's app printed for library/etc/getpwuid_spec.rb and
  # struct_group_spec.rb in run 43313316095. Each is a failure, named
  # by the spec file being loaded and the line of it nearest the error.
  def test_an_error_outside_any_example_is_a_failure_named_by_its_spec_file
    output = <<~OUT
      1)
      An exception occurred during: before :all ERROR
      Errno::ENOENT: No such file or directory - id
      /Users/a/RubySpec.app/fledge/app/spec/library/etc/getpwuid_spec.rb:17:in 'Kernel#`'
      /Users/a/RubySpec.app/fledge/app/spec/library/etc/getpwuid_spec.rb:17:in 'block (3 levels) in <top (required)>'
      /Users/a/RubySpec.app/fledge/app/spec/library/etc/getpwuid_spec.rb:14:in '<top (required)>'
      /Users/a/RubySpec.app/fledge/app/main.rb:47:in '<main>'

      2)
      An exception occurred during: Etc::Group ERROR
      Errno::ENOENT: No such file or directory - id
      /work/spec/core/etc/fixtures/common.rb:3:in 'IO.popen'
      /work/spec/library/etc/struct_group_spec.rb:6:in 'block (2 levels) in <top (required)>'
      /work/spec/library/etc/struct_group_spec.rb:4:in '<top (required)>'
      main.rb:47:in '<main>'

      3)
      An exception occurred during: after :all ERROR
      RuntimeError: no backtrace

      Finished in 1.0 seconds

      3 files, 0 examples, 0 expectations, 0 failures, 3 errors, 0 tagged
    OUT

    assert_equal [
      "library: An exception occurred during: before :all, at library/etc/getpwuid_spec.rb:17",
      "library: An exception occurred during: Etc::Group, at library/etc/struct_group_spec.rb:6",
      "An exception occurred during: after :all",
    ], RubySpec::Results.read(nil, output).failures.keys
    assert_equal "library: An exception occurred during: before :all, at library/etc/getpwuid_spec.rb:17",
      RubySpec::Results.read("library", output).failures.keys.first
    assert_includes RubySpec::Results.read(nil, output).failures.values.first, "Errno::ENOENT"
  end

  def test_a_run_that_stopped_has_no_totals
    assert_nil RubySpec::Results.read("core", "ruby 4.0.9\n...\n[BUG] Segmentation fault\n").totals
  end

  # Logcat dropped a fifth of the listing an Android emulator's app
  # printed in run 43350707323, and liblog can drop any entry
  # (docs/contributors/design/parity.md, "Traps"), so a phone's run writes
  # MSpec's description of the Ruby, its failures, and its totals to a file and prints where, and the comparison reads all of
  # them from there. The log is text and the file bytes, as the iOS run
  # of 43354884978 found when a failure's message held "ê".
  REPORT = <<~REPORT
    ruby 4.0.9 (2026-10-23 revision 3e93b23afc) +PRISM [aarch64-linux-android]

    1)
    core: Array#each yields FAILED
    Expected "ê"

    Finished in 1 second

    1 file, 1 example, 1 expectation, 1 failure, 0 errors, 0 tagged
  REPORT

  # The log's lines about the failures are not read: this one lost them.
  def test_a_phones_failures_and_totals_are_read_from_the_file_at_the_path_in_its_log
    log = "ruby 4.0.9\n1 file, 1 example, 1 expectation, 0 failures\nruby/spec report: in /data/user/0/a/cache/r.txt\n"
    text = RubySpec::Phone.report(log) { |path| (path == "/data/user/0/a/cache/r.txt") ? REPORT.b : "" }
    run = RubySpec::Results.read(nil, text)

    assert_equal ["core: Array#each yields"], run.failures.keys
    assert_equal "1 file, 1 example, 1 expectation, 1 failure, 0 errors, 0 tagged", run.totals
    assert_equal "4.0.9 (revision 3e93b23afc)", RubySpec::Phone.ruby(text)
  end

  def test_a_phones_run_whose_log_holds_no_report_path_is_refused_and_says_so
    error = assert_raises(RuntimeError) { RubySpec::Phone.report("ruby 4.0.9\n...\n") { raise "no file to read" } }

    assert_includes error.message, "printed no ruby/spec report path"
  end

  def test_a_phones_report_file_that_is_missing_or_empty_is_refused_and_says_so
    log = "ruby/spec report: in /data/user/0/a/cache/r.txt\n"
    error = assert_raises(RuntimeError) { RubySpec::Phone.report(log) { "" } }

    assert_includes error.message, "/data/user/0/a/cache/r.txt is missing or empty"
  end

  # Two examples can have one description, so the failures keyed by name
  # are fewer than the failures MSpec printed; the run counts what it
  # read.
  def test_a_run_counts_each_failure_it_reads_though_two_share_a_name
    totals = "1 file, 2 examples, 2 expectations, 2 failures, 0 errors, 0 tagged"
    output = "1)\nA FAILED\nx\n\n2)\nA FAILED\ny\n\nFinished in 1 second\n\n#{totals}\n"
    run = RubySpec::Results.read("core", output)

    assert_equal 1, run.failures.size
    assert_equal 2, run.reported
    assert_equal 2, run.counted
  end

  # A phone runs every directory in one process, and its formatter
  # names the directory before each description, after the hook an
  # error happened in; the host app's line with the status is not
  # MSpec's.
  def test_a_phones_run_names_each_failures_directory_itself
    entries = [
      "ruby 4.1.0preview1 (2026-10-11 master 2d08b5f42f) +PRISM [arm64-ios]",
      "",
      "1)",
      "language: The if expression returns nil FAILED",
      "Expected nil",
      "",
      "2)",
      "An exception occurred during: before :each",
      "library: Socket.getaddrinfo resolves ERROR",
      "SocketError: none",
      "",
      "3)",
      "An exception occurred during: loading /data/app/spec/library/prism/parse_spec.rb ERROR",
      "LoadError: cannot load such file -- prism",
      "",
      "Finished in 9.5 seconds",
      "",
      "3000 files, 40000 examples, 90000 expectations, 1 failure, 1 error, 0 tagged",
      "RubySpec exited with status 1",
    ]
    output = RubySpec::Phone.output(entries)
    result = RubySpec::Results.read(nil, output)

    assert_equal [
      "language: The if expression returns nil",
      "library: Socket.getaddrinfo resolves",
      "library: loading library/prism/parse_spec.rb",
], result.failures.keys
    assert_equal "3000 files, 40000 examples, 90000 expectations, 1 failure, 1 error, 0 tagged", result.totals
    refute_includes output, "exited with status"
  end

  # A phone's log holds standard error's lines among standard output's,
  # as two threads write them, as in run 43226291212 on an iPad. The
  # log is read for the report's path alone, which the app prints on a
  # line of its own, whatever lands around it.
  def test_the_report_path_is_read_from_a_log_that_holds_standard_error_too
    lines = [
      ["Default", "1 file, 1 example, 1 expectation, 1 failure, 0 errors, 0 tagged"],
      ["Error", "The rubyspec temp directory is not empty. Ensure that"],
      ["Default", "ruby/spec report: in /tmp/r.txt"],
    ]
    ndjson = lines.map { |type, text| JSON.generate({ "processID" => 7, "messageType" => type, "eventMessage" => text }) }.join("\n")
    log = RubySpec::Phone.output(MobileParity::IOS.messages(ndjson, 7, standard_error: true))

    assert_equal REPORT.b, RubySpec::Phone.report(log) { |path| (path == "/tmp/r.txt") ? REPORT : "" }
  end

  # The app and stock Ruby must be the same Ruby, as RUBY_DESCRIPTION
  # names it, whether a release's ("revision") or a preview's (its
  # branch).
  def test_a_phones_ruby_is_its_version_and_revision
    assert_equal "4.1.0preview1 (revision 2d08b5f42f)",
      RubySpec::Phone.ruby("ruby 4.1.0preview1 (2026-10-11 master 2d08b5f42f) +PRISM [arm64-darwin27]\n...")
    assert_equal "4.0.9 (revision 3e93b23afc)", RubySpec::Phone.ruby(OUTPUT)
    assert_raises(RuntimeError) { RubySpec::Phone.ruby("[BUG] Segmentation fault\n") }
  end

  LISTS = RubySpec::OutfitSet::Lists.new(
    failing: ["core: Process.spawn starts nothing"],
    files: %w[core/process/daemon_spec.rb library/etc],
    examples: ["Addrinfo#getnameinfo returns the node and service names"],
  )

  # mspec-run's arguments load the phones' formatter, leave out each
  # example and file Outfit's set leaves out on that phone, and run every
  # directory the desktop runs, optional included.
  def test_a_phones_arguments_leave_out_what_outfits_set_leaves_out
    arguments = RubySpec::Phone.arguments(LISTS)

    assert_equal ["-B", "../phone_config.rb", "--timeout", "300"], arguments.first(4)
    assert_equal RubySpec::DIRECTORIES, arguments & RubySpec::DIRECTORIES
    assert_equal ["^core/process/daemon_spec.rb", "^library/etc"], arguments.last(2)
    assert_operator arguments.index("^library/etc"), :>, arguments.index("security")
    assert_includes arguments, "optional"
  end

  # An example Outfit's set leaves out is the one with that description,
  # and no other example whose description holds it: mspec-run's -E
  # leaves out each of those too, unseen, where -P leaves out each
  # example its pattern matches.
  def test_a_phone_leaves_out_only_the_examples_with_the_descriptions_outfits_set_gives
    arguments = RubySpec::Phone.arguments(LISTS)
    patterns = arguments.each_cons(2).filter_map { |flag, value| Regexp.new(value) if flag == "-P" }

    refute_includes arguments, "-E"
    assert_equal 1, patterns.size
    assert_match patterns.first, "Addrinfo#getnameinfo returns the node and service names"
    refute_match patterns.first, "Addrinfo#getnameinfo returns the node and service names for an IPv6 address"
    refute_match patterns.first, "Socket Addrinfo#getnameinfo returns the node and service names"
  end

  # What mspec-run prints for a directory whose run found +failures+ and
  # loaded +files+ spec files.
  def finished(files:, failures: 0, directory: "core")
    failed = Array.new(failures) { |index| "#{index + 1})\nArray#first fails FAILED\nExpected 1 == 2\n" }
    RubySpec::Results.read(directory, "#{failed.join("\n")}\nFinished in 1 second\n\n#{files} files, 9 examples, 9 expectations, #{failures} failures, 0 errors, 0 tagged\n")
  end

  def test_a_run_that_finished_with_no_failure_and_every_spec_file_has_no_problem
    assert_empty finished(files: 2159).problems(2159)
  end

  # Nothing says how many examples a ruby should run, since each system's
  # guards leave out another set. A run that did not load a spec file its
  # directory holds is the one way left to run fewer than it should.
  def test_a_run_that_loaded_fewer_spec_files_than_its_directory_holds_has_a_problem
    assert_equal ["core: ran 2158 of the 2159 spec files it holds"], finished(files: 2158).problems(2159)
  end

  def test_a_failure_is_a_problem_with_what_mspec_printed_about_it
    problems = finished(files: 3, failures: 1).problems(3)

    assert_equal 1, problems.size
    assert_includes problems.first, "core: Array#first fails failed:\n    Expected 1 == 2"
  end

  def test_a_run_that_did_not_finish_is_a_problem_with_the_last_lines_it_printed
    stopped = RubySpec::Results.read("core", "ruby/spec is of revision 8e92f5f0cb, but this Ruby is ruby 4.1.0preview2 (2026-12-08 master 30054fe83a)\n")

    assert_equal ["core: the run did not finish, and printed last:\n    ruby/spec is of revision 8e92f5f0cb, but this Ruby is ruby 4.1.0preview2 (2026-12-08 master 30054fe83a)"],
      stopped.problems(2159)
  end

  def test_a_report_that_names_fewer_failures_than_its_totals_count_is_a_problem
    run = RubySpec::Results.read("core", "Finished in 1 second\n\n1 file, 9 examples, 9 expectations, 2 failures, 0 errors, 0 tagged\n")

    assert_includes run.problems(1), "core: the totals count 2 failures and errors, but 0 are named"
  end

  SOURCES = {
    "outfit-ruby-source" => { "revision" => "8e92f5f0cb", "url" => "https://github.com/ruby/ruby/archive/8e92f5f0cb.tar.gz", "sha256" => "ab" * 32 },
  }.freeze

  # The specs are those of the Ruby the app's ruby is built from, which is
  # the one Outfit's release built, for every platform.
  def test_the_specs_are_from_the_source_of_outfits_revision
    specs = RubySpec::Specs.for(sources: SOURCES)

    assert_equal ["https://github.com/ruby/ruby/archive/8e92f5f0cb.tar.gz", "ab" * 32, "8e92f5f0cb"], [specs.url, specs.sha256, specs.revision]
    assert_equal ["https://codeload.github.com/ruby/ruby/tar.gz/8e92f5f0cb"], specs.mirrors
  end

  def test_the_pins_of_the_repository_give_the_specs
    assert_equal YAML.safe_load_file(File.join(__dir__, "../runtime/sources.yml")).dig("outfit-ruby-source", "url"), RubySpec::Specs.for.url
  end

  def test_the_source_is_the_one_folder_its_archive_unpacks_to
    Dir.mktmpdir do |folder|
      Dir.mkdir(File.join(folder, "ruby-8e92f5f0cb11"))
      File.write(File.join(folder, "pax_global_header"), "")
      specs = RubySpec::Specs.for(sources: SOURCES)

      assert_equal File.join(folder, "ruby-8e92f5f0cb11"), specs.folder_in(folder)
      Dir.mkdir(File.join(folder, "other"))
      assert_raises(RuntimeError) { specs.folder_in(folder) }
    end
  end

  # An app whose Ruby is of another revision than its specs fails examples
  # that its own Ruby passes, or passes ones it should fail.
  def test_the_app_stops_before_any_spec_when_its_ruby_is_not_of_the_specs_revision
    Dir.mktmpdir do |folder|
      FileUtils.cp(File.join(ROOT, "tasks/ruby_spec/main.rb"), folder)
      File.write(File.join(folder, "revision.txt"), "0123456789\n")
      output, status = Open3.capture2e(RbConfig.ruby, File.join(folder, "main.rb"))

      refute_predicate status, :success?
      assert_includes output, "ruby/spec is of revision 0123456789, but this Ruby is #{RUBY_DESCRIPTION}"
      File.write(File.join(folder, "revision.txt"), "#{RUBY_DESCRIPTION[/\h{10}/]}\n")
      output, = Open3.capture2e(RbConfig.ruby, File.join(folder, "main.rb"))

      refute_includes output, "ruby/spec is of revision"
    end
  end

  def test_a_phone_runs_every_spec_file_but_those_it_leaves_out_whole
    Dir.mktmpdir do |folder|
      files = %w[
        core/array/each_spec.rb
        command_line/dash_e_spec.rb
        library/etc/getpwuid_spec.rb
        library/etc/sub/struct_spec.rb
        core/process/daemon_spec.rb
        optional/capi/array_spec.rb
      ]
      files.each do |file|
        FileUtils.mkdir_p(File.dirname(File.join(folder, "spec", file)))
        File.write(File.join(folder, "spec", file), "")
      end
      nothing = RubySpec::OutfitSet::Lists.new(failing: [], files: [], examples: [])

      assert_equal 3, RubySpec::Phone.held(folder, LISTS), "daemon_spec.rb and everything of library/etc are left out"
      assert_equal 6, RubySpec::Phone.held(folder, nothing), "every spec file runs"
    end
  end

  LOG = "ruby/spec report: in /report.txt\n"

  def phone_run(report, held: 2, target: "arm64-ios-simulator")
    Dir.mktmpdir do |folder|
      out = StringIO.new
      phone = RubySpec::Phone.new("ios", work: File.join(folder, "work"), out: File.join(folder, "out"), runtimes: folder, log: out, lists: LISTS)
      FileUtils.mkdir_p(File.join(folder, "out"))
      held.times do |index|
        file = File.join(folder, "work", "build", "ruby_spec", "spec", "core", "file#{index}_spec.rb")
        FileUtils.mkdir_p(File.dirname(file))
        File.write(file, "")
      end
      passed = phone.__send__(:judge, [LOG], target, "iPhone 17") { report }
      yield passed, out.string if block_given?
      passed
    end
  end

  def report(failures, files: 2)
    failed = failures.each_with_index.map { |name, index| "#{index + 1})\n#{name} FAILED\nExpected 1 == 2\n" }
    "ruby 4.1.0 (2026-12-08 master 30054fe83a)\n#{failed.join("\n")}\nFinished in 1 second\n\n" \
      "#{files} files, 9 examples, 9 expectations, #{failures.size} failures, 0 errors, 0 tagged\n"
  end

  def test_a_phones_run_passes_when_its_only_failures_are_outfits_and_it_loaded_every_file
    assert phone_run(report(LISTS.failing), held: 2) { |_, printed| assert_includes printed, "passed" }
  end

  # An example of Outfit's set that passes in Fledge's app is no problem:
  # Outfit's harness and Fledge's differ.
  def test_a_phones_run_passes_when_an_example_of_outfits_set_passes
    assert phone_run(report([]), held: 2) { |_, printed| assert_includes printed, "with 0 failures in Outfit's set and 0 justified" }
  end

  def test_a_phones_run_fails_on_a_failure_outside_outfits_set_and_says_which
    refute phone_run(report([*LISTS.failing, "core: Array#first returns nothing"])) { |_, printed|
      assert_includes printed, "core: Array#first returns nothing failed:"
      assert_includes printed, "1 problems"
    }
  end

  def test_a_phones_run_fails_when_it_loaded_fewer_files_than_it_runs
    refute phone_run(report(LISTS.failing, files: 1)) { |_, printed| assert_includes printed, "ran 1 of the 2 spec files it holds" }
  end

  # JUSTIFIED_FAILURES is the one place that names a failure that is not
  # Outfit's, each with its reason: on an iPhone, the two examples of
  # Process.setrlimit of the stack, which iOS refuses in an app linked
  # with a stack size.
  def test_the_only_failures_outside_the_set_are_iphones_two_of_setrlimit_each_with_its_reason
    justified = RubySpec::Phone::JUSTIFIED_FAILURES

    assert_equal %w[ios], justified.keys
    setrlimit = [
      "core: Process.setrlimit when passed a Symbol coerces :STACK into RLIMIT_STACK",
      "core: Process.setrlimit when passed a String coerces 'STACK' into RLIMIT_STACK",
    ]
    assert_equal setrlimit, justified.fetch("ios").keys
    justified.fetch("ios").each_value { |reason| assert_includes reason, "linked with a stack size" }
  end

  # A justified failure is no problem, and the summary counts it apart
  # from Outfit's set.
  def test_a_phones_run_passes_with_its_justified_failures_and_counts_them_apart
    justified = RubySpec::Phone::JUSTIFIED_FAILURES.fetch("ios").keys

    assert phone_run(report([*LISTS.failing, *justified]), held: 2) { |_, printed| assert_includes printed, "with 1 failures in Outfit's set and 2 justified" }
  end

  SYSLOG = "library: Syslog.log accepts undefined priorities"

  # A desktop's run, judged by +platform+'s rules, of +failures+ in
  # +files+ spec files of a directory that holds 2, with Outfit's lists
  # naming SYSLOG as the one example that may fail.
  def desktop_run(platform, failures, files: 2)
    Dir.mktmpdir do |folder|
      out = StringIO.new
      lists = RubySpec::OutfitSet::Lists.new(failing: [SYSLOG], files: [], examples: [])
      spec = RubySpec.new(platform: Fledge::Platform.find(platform), work: File.join(folder, "work"), out: File.join(folder, "out"), runtimes: folder, log: out, lists:)
      FileUtils.mkdir_p(File.join(folder, "out"))
      run = RubySpec::Results.read("library", report(failures.map { |name| name.delete_prefix("library: ") }, files:))
      problems = spec.__send__(:problems, [run], { "library" => 2 })
      spec.__send__(:report, [run], problems)
      yield problems, out.string if block_given?
      problems.empty?
    end
  end

  # A musl Linux desktop takes Outfit's set as a phone does: its listed
  # example may fail, and the summary counts it.
  def test_a_musl_desktops_run_passes_when_its_only_failure_is_outfits
    assert desktop_run("x86_64-linux-musl", [SYSLOG]) { |_, printed| assert_includes printed, "1 failures in Outfit's set" }
    assert desktop_run("aarch64-linux-musl", [])
  end

  def test_a_musl_desktops_run_fails_on_a_failure_outside_outfits_set
    refute desktop_run("aarch64-linux-musl", [SYSLOG, "library: Time.at fails"]) { |problems, _| assert_equal 1, problems.size }
  end

  # Every other desktop is held to every example passing, whatever Outfit
  # lists for another platform.
  def test_a_glibc_desktops_run_fails_on_any_failure
    refute desktop_run("x86_64-linux", [SYSLOG])
    refute desktop_run("arm64-darwin", [SYSLOG])
  end

  SET_SOURCES = {
    "outfit-build-tools" => { "revision" => "5bd945b210c2", "url" => "https://github.com/outfit-rb/build-tools/archive/5bd945b210c2.tar.gz", "sha256" => "ab" * 32 },
  }.freeze

  def test_the_set_is_the_archive_of_the_pinned_commit_of_outfits_builder
    set = RubySpec::OutfitSet.for(sources: SET_SOURCES)

    assert_equal ["https://github.com/outfit-rb/build-tools/archive/5bd945b210c2.tar.gz", "ab" * 32, "5bd945b210c2"], [set.url, set.sha256, set.revision]
    assert_equal ["https://codeload.github.com/outfit-rb/build-tools/tar.gz/5bd945b210c2"], set.mirrors
    assert_equal YAML.safe_load_file(File.join(ROOT, "runtime/sources.yml")).dig("outfit-build-tools", "url"), RubySpec::OutfitSet.for.url
  end

  # What an unpacked archive of the builder holds that the reader needs:
  # tasks/ruby_spec.rb with the two lists, which ends as the real one
  # does, requiring a file of a submodule the archive lacks.
  def builder(folder, failing: '{ "ios" => { "core: A#a fails" => "why" }, "android" => { "core: B#b fails" => "why" }, "x86_64-linux-musl" => { "library: C.c fails" => "why" }, "aarch64-linux-musl" => {} }',
    left_out: '{ "ios" => [LeftOut.new("r", %w[core/a_spec.rb], ["an example"])], "android" => [LeftOut.new("r", [], ["another"])] }', tail: 'require_relative "../patches/lib/series"'
  )
    FileUtils.mkdir_p(File.join(folder, "tasks"))
    File.write(File.join(folder, "tasks", "ruby_spec.rb"), <<~RUBY)
      module RubySpec
        module Phone
          LeftOut = Struct.new(:reason, :files, :examples)
          LEFT_OUT = #{left_out}
        end
        FAILING = #{failing}
      end
      #{tail}
    RUBY
    folder
  end

  def test_the_lists_are_read_from_the_builders_own_file_in_a_ruby_of_its_own
    Dir.mktmpdir do |folder|
      lists = RubySpec::OutfitSet.for(sources: SET_SOURCES).lists(builder(folder))

      assert_equal %w[ios android x86_64-linux-musl aarch64-linux-musl], lists.keys
      assert_equal [["core: A#a fails"], %w[core/a_spec.rb], ["an example"]], lists.fetch("ios").to_h.values
      assert_equal [["core: B#b fails"], [], ["another"]], lists.fetch("android").to_h.values
    end
  end

  # Outfit's set leaves nothing out on a musl Linux platform: its run is
  # a desktop's, and only examples that may fail are listed.
  def test_a_musl_platform_has_examples_that_may_fail_and_leaves_nothing_out
    Dir.mktmpdir do |folder|
      lists = RubySpec::OutfitSet.for(sources: SET_SOURCES).lists(builder(folder))

      assert_equal [["library: C.c fails"], [], []], lists.fetch("x86_64-linux-musl").to_h.values
      assert_equal [[], [], []], lists.fetch("aarch64-linux-musl").to_h.values
    end
  end

  def test_a_musl_platform_with_no_list_of_examples_that_may_fail_is_an_error
    Dir.mktmpdir do |folder|
      failing = '{ "ios" => {}, "android" => {}, "x86_64-linux-musl" => {} }'
      error = assert_raises(RuntimeError) { RubySpec::OutfitSet.for(sources: SET_SOURCES).lists(builder(folder, failing:)) }

      assert_equal "Outfit's set at build-tools 5bd945b210c2 has no list of examples that may fail on aarch64-linux-musl", error.message
    end
  end

  def test_a_builder_whose_file_defines_no_lists_is_an_error_that_says_where_loading_stopped
    Dir.mktmpdir do |folder|
      FileUtils.mkdir_p(File.join(folder, "tasks"))
      File.write(File.join(folder, "tasks", "ruby_spec.rb"), "require_relative '../patches/lib/series'\n")
      error = assert_raises(RuntimeError) { RubySpec::OutfitSet.for(sources: SET_SOURCES).lists(folder) }

      assert_includes error.message, "reading Outfit's set at build-tools 5bd945b210c2 failed"
      assert_includes error.message, "loading stopped at: cannot load such file"
    end
  end

  def test_a_phone_whose_lists_are_empty_has_those_lists
    Dir.mktmpdir do |folder|
      lists = RubySpec::OutfitSet.for(sources: SET_SOURCES).lists(builder(folder, failing: '{ "ios" => {}, "android" => {}, "x86_64-linux-musl" => {}, "aarch64-linux-musl" => {} }', left_out: '{ "ios" => [], "android" => [] }'))

      assert_equal [[], [], []], lists.fetch("android").to_h.values
      assert_equal [[], [], []], lists.fetch("ios").to_h.values
    end
  end

  def test_a_phone_with_no_list_of_examples_that_may_fail_is_an_error
    Dir.mktmpdir do |folder|
      error = assert_raises(RuntimeError) { RubySpec::OutfitSet.for(sources: SET_SOURCES).lists(builder(folder, failing: '{ "ios" => { "x" => "y" }, "x86_64-linux-musl" => {}, "aarch64-linux-musl" => {} }')) }

      assert_equal "Outfit's set at build-tools 5bd945b210c2 has no list of examples that may fail on android", error.message
    end
  end

  def test_a_phone_with_no_list_of_what_is_left_out_is_an_error
    Dir.mktmpdir do |folder|
      error = assert_raises(RuntimeError) { RubySpec::OutfitSet.for(sources: SET_SOURCES).lists(builder(folder, left_out: '{ "ios" => [LeftOut.new("r", ["f"], [])] }')) }

      assert_equal "Outfit's set at build-tools 5bd945b210c2 has no list of what is left out on android", error.message
    end
  end
end

# The extensions of optional's specs of the C API, compiled for a phone
# before its app is built, where the specs look for them.
class RubySpecCApiExtensionsTest < Minitest::Test
  Library = Struct.new(:path)

  def project(folder, *names)
    ext = File.join(folder, "spec", "optional", "capi", "ext")
    FileUtils.mkdir_p(ext)
    names.each { |name| File.write(File.join(ext, "#{name}_spec.c"), "/* #{name} */") }
    File.write(File.join(ext, "rubyspec.h"), "/* header */")
    folder
  end

  def extensions(folder)
    RubySpec::CApiExtensions.new(phone: "ios", runtimes: folder, work: File.join(folder, "work"), log: StringIO.new)
  end

  # Builds what each extconf.rb names, as mkmf would, in its folder, and
  # records what it was given.
  def builder(built)
    lambda do |target, gem, folder, extconf, args, rust:|
      built << [target, gem.to_s, folder, extconf, args, rust, Dir.children(folder).sort]
      name = File.read(File.join(folder, extconf))[/create_makefile\("([^"]+)"\)/, 1]
      File.write(File.join(folder, "#{name}.bundle"), name)
      Library.new(File.join(folder, "#{name}.bundle"))
    end
  end

  def test_each_extension_is_built_from_its_source_and_the_header_and_goes_beside_main_rb
    Dir.mktmpdir do |folder|
      project(folder, "array", "string")
      built = []
      build = builder(built)
      files = extensions(folder).compile(folder, :simulator, build)

      assert_equal %w[array string].map { |name| File.join(folder, "c_api_extensions", "#{name}_spec.bundle") }, files.sort
      assert_equal %w[array_spec string_spec], files.sort.map { |file| File.read(file) }
      assert_equal [[:simulator, "ruby/spec", "extconf.rb", [], false]] * 2, built.map { |each| each.values_at(0, 1, 3, 4, 5) }
      built.each { |each| assert_equal ["#{File.basename(each[2])}.c", "extconf.rb", "rubyspec.h"].sort, each[6] }
    end
  end

  # What compile_extension asks mkmf for: an extension named for its
  # spec, compiled with its flag for C before C99.
  def test_an_extconf_asks_mkmf_for_what_the_specs_helper_asks_for
    assert_equal "require \"mkmf\"\nappend_cflags \"-Wno-declaration-after-statement\"\ncreate_makefile(\"array_spec\")\n",
      RubySpec::CApiExtensions.extconf("array_spec")
  end

  # The phones' formatter, which runs in the app, takes the files from
  # the folder they were compiled into.
  def test_the_phones_formatter_takes_the_extensions_from_the_folder_they_go_to
    assert_includes File.read(File.join(RubySpecTest::ROOT, "tasks", "ruby_spec", "phone_config.rb")),
      %(File.join(File.dirname(HELPERS), "#{RubySpec::CApiExtensions::FOLDER}"))
  end

  def test_an_extension_that_does_not_compile_stops_the_check
    Dir.mktmpdir do |folder|
      project(folder, "array")
      build = Struct.new(:x) { def call(*, **) = raise(Fledge::Error, "compiling ruby/spec's extension extconf.rb failed") }.new(nil)

      assert_raises(Fledge::Error) { extensions(folder).compile(folder, :simulator, build) }
    end
  end
end
