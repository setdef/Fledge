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

  # Every example that runs on a desktop must pass, whatever it does in
  # a plain ruby, so a justification is for a phone alone.
  def test_no_justification_holds_on_a_desktop
    desktops = RubySpec::JUSTIFIED.flat_map(&:platforms) - RubySpec::PHONES

    assert_empty desktops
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

  # mspec-run's arguments load the phones' formatter, leave out each
  # excluded example and file on that phone, and run the desktop's
  # directories, each exclusion with its reason: iOS leaves out
  # command_line, which starts ruby, and Android, which has a ruby
  # program, runs it.
  def test_a_phones_arguments_leave_out_what_no_phone_can_run
    %w[ios android].each do |phone|
      arguments = RubySpec::Phone.arguments(phone)

      assert_equal ["-B", "../phone_config.rb"], arguments.first(2)
      RubySpec::Phone::EXCLUDED.each do |exclusion|
        refute_empty exclusion.reason
        pairs = arguments.each_cons(2).to_a
        exclusion.examples.each { |example| assert_equal exclusion.applies?(phone), pairs.include?(["-E", example]) }
        (exclusion.files - exclusion.keep.keys).each do |file|
          assert_equal exclusion.applies?(phone), arguments.include?("^#{file}")
          assert_operator arguments.index("^#{file}"), :>, arguments.index("security") if exclusion.applies?(phone)
        end
        exclusion.keep.each do |file, descriptions|
          assert_includes exclusion.files, file
          refute_includes arguments, "^#{file}"
          descriptions.each { |description| assert_equal exclusion.applies?(phone), arguments.include?("--ruby-spec-keep=#{file}:#{description}") }
        end
      end
      assert_equal RubySpec::Phone::DIRECTORIES, arguments & RubySpec::DIRECTORIES
      refute_includes arguments, "optional"
    end
    assert_includes RubySpec::Phone.arguments("ios"), "^command_line"
    refute_includes RubySpec::Phone.arguments("android"), "^command_line"
  end

  # iOS left out every example of Process.kill's file and of the files
  # about starting a program, at least 21 of which start nothing; only
  # those that start a program stay out.
  def test_ios_runs_the_examples_of_its_process_files_that_start_nothing
    arguments = RubySpec::Phone.arguments("ios")

    refute_includes arguments, "^core/process/kill_spec.rb"
    refute_includes arguments, "Process.kill checks for existence and permissions to signal a process"
    assert_includes arguments, "Process.kill accepts a Symbol as a signal name"
    assert_includes arguments, "--ruby-spec-keep=core/process/wait_spec.rb:Process.wait raises an Errno::ECHILD if there are no child processes"
    assert_includes arguments, "^core/io/popen_spec.rb"
    assert_operator arguments.grep(/\A--ruby-spec-keep=/).size, :>=, 15
  end

  # Each of these starts id before any example, which iOS lets no app
  # do; run 43313316095 showed their errors once the reader read them.
  def test_ios_leaves_out_the_etc_files_that_start_id_before_any_example
    files = %w[getpwuid_spec.rb struct_group_spec.rb struct_passwd_spec.rb].map { |file| "^library/etc/#{file}" }

    assert_empty files - RubySpec::Phone.arguments("ios")
    assert_empty files & RubySpec::Phone.arguments("android")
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
    "ruby" => { "platforms" => { "arm64-darwin" => { "build" => "outfit" } } },
    "outfit-ruby-source" => { "revision" => "8e92f5f0cb", "url" => "https://github.com/ruby/ruby/archive/8e92f5f0cb.tar.gz", "sha256" => "ab" * 32 },
    "mobile" => { "ruby-ios" => { "url" => "https://cache.ruby-lang.org/pub/ruby/4.1/ruby-4.1.9.tar.gz", "sha256" => "cd" * 32 } },
  }.freeze

  # The specs are those of the Ruby the app's ruby is built from, which its
  # pin says: Outfit's source where the platform takes Outfit's ruby, and
  # the release's tarball where Fledge builds it.
  def test_a_platform_that_takes_outfits_ruby_takes_its_specs_from_the_source_of_outfits_revision
    specs = RubySpec::Specs.for("arm64-darwin", sources: SOURCES)

    assert_equal ["https://github.com/ruby/ruby/archive/8e92f5f0cb.tar.gz", "ab" * 32, "8e92f5f0cb"], [specs.url, specs.sha256, specs.revision]
    assert_equal ["https://codeload.github.com/ruby/ruby/tar.gz/8e92f5f0cb"], specs.mirrors
  end

  def test_a_phone_takes_its_specs_from_the_tarball_of_the_release_its_ruby_is_built_from
    specs = RubySpec::Specs.for("ios", sources: SOURCES)

    assert_equal ["https://cache.ruby-lang.org/pub/ruby/4.1/ruby-4.1.9.tar.gz", "cd" * 32, nil], [specs.url, specs.sha256, specs.revision]
    assert_empty specs.mirrors
  end

  def test_a_phone_whose_ruby_pin_says_outfit_takes_outfits_source
    sources = SOURCES.merge("ruby" => { "platforms" => { "ios" => { "build" => "outfit" } } })

    assert_equal "8e92f5f0cb", RubySpec::Specs.for("ios", sources:).revision
  end

  def test_the_pins_of_the_repository_give_every_desktop_platform_its_specs
    (Fledge::Platform::NAMES + %w[ios android]).each { |name| assert_match(/\Ahttps:/, RubySpec::Specs.for(name).url) }
    assert_equal "https://github.com/ruby/ruby/archive/8e92f5f0cb.tar.gz", RubySpec::Specs.for("x64-mingw-ucrt").url
  end

  def test_the_revision_of_a_releases_tarball_is_the_one_in_its_revision_h
    Dir.mktmpdir do |folder|
      File.write(File.join(folder, "revision.h"), %(#define RUBY_REVISION "30054fe83a"\n#define RUBY_FULL_REVISION "30054fe83a46d4a4"\n))

      assert_equal "30054fe83a", RubySpec::Specs.for("ios", sources: SOURCES).revision_in(folder)
      assert_equal "8e92f5f0cb", RubySpec::Specs.for("arm64-darwin", sources: SOURCES).revision_in(folder)
      File.write(File.join(folder, "revision.h"), "")
      assert_raises(RuntimeError) { RubySpec::Specs.for("ios", sources: SOURCES).revision_in(folder) }
    end
  end

  def test_the_source_is_the_one_folder_its_archive_unpacks_to
    Dir.mktmpdir do |folder|
      Dir.mkdir(File.join(folder, "ruby-8e92f5f0cb11"))
      File.write(File.join(folder, "pax_global_header"), "")
      specs = RubySpec::Specs.for("arm64-darwin", sources: SOURCES)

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

  # A justification names the examples it explains, each of which must
  # fail in every run of its platforms: iOS's Process.egid= stopped
  # failing and its pattern still passed every run, and the setuid
  # pattern explained any failure of six predicates.
  def test_a_justification_explains_a_failure_on_its_platforms_only
    grpowned = "core: File.grpowned? takes non primary groups into account"
    justified = -> (name, platform) { RubySpec::JUSTIFIED.any? { |justification| justification.explains?(name, platform) } }

    assert justified.(grpowned, "arm64-ios-simulator")
    refute justified.(grpowned, "x86_64-linux-android")
    refute justified.("core: File.grpowned? takes some other account", "arm64-ios-simulator")
    refute justified.(grpowned, "x86_64-linux")
  end

  def test_a_justification_must_name_each_example_it_explains_among_the_failures_of_every_run_of_its_platforms
    grpowned = "core: File.grpowned? takes non primary groups into account"
    unused = RubySpec::Justification.unused(RubySpec::JUSTIFIED, [grpowned], "arm64-ios-simulator")

    refute_includes unused, grpowned
    assert_includes unused, "core: File::Stat#grpowned? takes non primary groups into account"
    assert_empty RubySpec::Justification.unused(RubySpec::JUSTIFIED, [], "x86_64-linux")
    pattern = RubySpec::Justification.new(examples: [/\Acore: Foo/], platforms: ["a"], reason: "r")
    assert_equal ["/\\Acore: Foo/"], RubySpec::Justification.unused([pattern], [], "a")
    assert_empty RubySpec::Justification.unused([pattern], ["core: Foo bar"], "a")
  end

  def test_a_phone_runs_every_spec_file_but_those_it_leaves_out_whole
    Dir.mktmpdir do |folder|
      files = %w[
        core/array/each_spec.rb
        command_line/dash_e_spec.rb
        library/open3/popen3_spec.rb
        core/process/spawn_spec.rb
        core/io/tty_spec.rb
        optional/capi/array_spec.rb
      ]
      files.each do |file|
        FileUtils.mkdir_p(File.dirname(File.join(folder, "spec", file)))
        File.write(File.join(folder, "spec", file), "")
      end

      assert_equal 3, RubySpec::Phone.held(folder, "ios"), "optional, command_line and open3 never run; spawn and tty run in part"
      assert_equal 5, RubySpec::Phone.held(folder, "android"), "Android leaves out only what it cannot run"
    end
  end

  LOG = "ruby/spec report: in /report.txt\n"

  def phone_run(report, held: 2, target: "arm64-ios-simulator")
    Dir.mktmpdir do |folder|
      out = StringIO.new
      phone = RubySpec::Phone.new("ios", work: File.join(folder, "work"), out: File.join(folder, "out"), runtimes: folder, log: out)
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

  def test_a_phones_run_passes_when_its_only_failures_are_justified_and_it_loaded_every_file
    others = RubySpec::JUSTIFIED.select { |justification| justification.platforms.include?("arm64-ios-simulator") }.flat_map(&:examples)
    assert phone_run(report(others), held: 2) { |_, printed| assert_includes printed, "passed" }
    assert_includes others, "core: File.grpowned? takes non primary groups into account"
  end

  def test_a_phones_run_fails_on_a_failure_nothing_justifies_and_says_which
    others = RubySpec::JUSTIFIED.select { |justification| justification.platforms.include?("arm64-ios-simulator") }.flat_map(&:examples)
    refute phone_run(report([*others, "core: Array#first returns nothing"])) { |_, printed|
      assert_includes printed, "core: Array#first returns nothing failed:"
      assert_includes printed, "1 problems"
    }
  end

  def test_a_phones_run_fails_when_a_justification_explains_no_failure_or_it_loaded_fewer_files
    refute phone_run(report([])) { |_, printed| assert_includes printed, "a justification explains no failure of this run: core: File.grpowned?" }
    others = RubySpec::JUSTIFIED.select { |justification| justification.platforms.include?("arm64-ios-simulator") }.flat_map(&:examples)
    refute phone_run(report(others, files: 1)) { |_, printed| assert_includes printed, "ran 1 of the 2 spec files it holds" }
  end
end
