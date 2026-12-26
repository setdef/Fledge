# frozen_string_literal: true

require_relative "test_helper"
require "stringio"
require "tmpdir"
require "fledge/cli"

# fledge ios and fledge android: how each reads its command, project or
# run, and what run does with the project it writes and the status the
# app's program ends with. test/mobile_build_test.rb writes projects,
# and test/integration/phone_test_command_test.rb runs programs on a
# Simulator and an emulator.
class PhoneCommandTest < Minitest::Test
  Run = Fledge::CLI::Phone::Run
  IOS = Fledge::MobilePlatform.new(name: "ios")
  # The computer the tests of the iOS commands stand on, on every system.
  MAC = Gem::Platform.new("arm64-darwin-24")
  ANDROID = Fledge::MobilePlatform.new(name: "android")

  def setup
    @dir = Dir.mktmpdir
    File.write(File.join(@dir, "fledge.kdl"), "name Basket\nidentifier \"com.example.Basket\"\n")
    FileUtils.mkdir_p(File.join(@dir, "test"))
    @program = File.join(@dir, "test", "phone.rb")
    File.write(@program, "puts 1\n")
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # Runs fledge with +argv+ and returns its standard output, standard
  # error, and exit status.
  def fledge(*argv)
    out = StringIO.new
    err = StringIO.new
    status = Fledge::CLI.new(out:, err:).call(argv)
    [out.string, err.string, status]
  end

  # The options of +argv+ after fledge ios +command+.
  def values(command, argv) = Fledge::CLI::CommandLine.values_of(["ios", command], argv)

  def project_options(argv) = Fledge::CLI::Build::Options.of(values("project", argv))

  def run_options(argv) = Run::Options.of(values("run", argv))

  # fledge build ios wrote the phone's project; with no folder of that
  # name, fledge build names the command that writes it now.
  def test_build_with_a_phones_name_names_the_phones_command
    Dir.chdir(@dir) do
      out, err, status = fledge("build", "ios")

      assert_equal [2, ""], [status, out]
      assert_equal "fledge build: builds the app for this computer, and finds no ios here to build. " \
        "Write the phone's project with fledge ios project.\n", err.lines.first
    end
  end

  # A phone's command needs one of its own, as Usage's
  # subcommand_required has it.
  def test_a_phone_without_a_command_is_a_usage_error
    out, err, status = fledge("ios")

    assert_equal [2, ""], [status, out]
    assert_match(/\Afledge ios: needs a command, project, vendor, or run, such as fledge ios project\nUsage: /, err)
  end

  def test_an_unknown_command_of_a_phone_is_a_usage_error
    _, err, status = fledge("android", "frobnicate")

    assert_equal 2, status
    assert_match(/\Afledge android: 'frobnicate' is not a fledge android command: it takes project or run\n/, err)
  end

  # A mistake in project's or run's arguments names that command.
  def test_a_commands_usage_error_names_the_phone_and_the_command
    {
      %w[ios project --sign me] => "fledge ios project: --sign signs desktop apps; sign a phone's app with Xcode or Gradle\n",
      %w[android project a b] => "fledge android project: takes one PATH, but got 'a' and 'b'\n",
      %w[ios run --frobnicate] => "fledge ios run: unrecognized option '--frobnicate'\n",
    }.each do |argv, first|
      _, err, status = fledge(*argv)

      assert_equal 2, status, argv.inspect
      assert_equal first, err.lines.first
    end
  end

  # project's PATH is a path, whatever its name.
  def test_project_reads_a_phones_name_as_a_path
    assert_equal "android", project_options(%w[android]).path
    assert_equal ".", project_options(%w[-o out]).path
  end

  def test_run_reads_one_path_and_its_options
    assert_equal Run::Options.new(path: ".", out: "dist/test", device: nil), run_options([])
    assert_equal Run::Options.new(path: "test/phone.rb", out: "dist/test", device: nil), run_options(%w[test/phone.rb])
    assert_equal Run::Options.new(path: "ios", out: "o", device: "emulator-5554"), run_options(%w[-o o -d emulator-5554 -- ios])
    assert_equal Run::Options.new(path: "t.rb", out: "o", device: "U"), run_options(%w[--out=o t.rb --device=U])
    assert_equal Run::Options.new(path: ".", out: "./-x", device: "-U"), run_options(%w[--out=./-x --device=-U])
  end

  def test_runs_arguments_are_refused_as_usage_errors
    {
      %w[a.rb b.rb] => /takes one PATH, but got 'a.rb' and 'b.rb'/,
      %w[a.rb --sign x] => /--sign signs desktop apps; sign a phone's app with Xcode or Gradle/,
      %w[a.rb --frobnicate] => /unrecognized option '--frobnicate'/,
      %w[a.rb -o] => /-o needs a DIR/,
      %w[a.rb --device] => /--device needs a UDID/,
      %w[--out=] => /--out needs a DIR/,
      %w[--out --device U] => /--out needs a DIR, but the next word, '--device', starts with a dash; write a value that starts with a dash as --out=VALUE/,
      %w[-d -o] => /-d needs a UDID, but the next word, '-o', starts with a dash; write a value that starts with a dash as --device=VALUE/,
    }.each do |argv, message|
      assert_match message, assert_raises(Fledge::UsageError, argv.inspect) { run_options(argv) }.message
    end
  end

  # Runs fledge PHONE run with +argv+, building with +built+ (the status
  # the build returns, the project's folder printed) and running with
  # +status+, and returns its status, what it printed to the error
  # stream, and what build and run were given.
  def run_command(argv, phone: IOS, built: 0, status: 0)
    err = StringIO.new
    calls = []
    build = lambda do |options, printed|
      calls << [:build, options]
      printed.puts File.join(@dir, "dist", "test", "Basket-ios")
      built
    end
    run = lambda do |platform, app, project, device|
      calls << [:run, platform.name, app.name, app.identity.identifier, project, device]
      status
    end
    result = Run.new(out: StringIO.new, err:, phone:, build:, run:, host: MAC).call(argv)
    [result, err.string, calls]
  end

  def test_run_writes_the_project_with_the_program_in_place_of_the_apps_then_runs_it
    status, _, calls = run_command(["-o", File.join(@dir, "dist", "test"), "-d", "U1", @program])

    assert_equal 0, status
    assert_equal [
      [:build, built_from(File.join(@dir, "dist", "test"), @program)],
      [:run, "ios", "Basket", "com.example.Basket", File.join(@dir, "dist", "test", "Basket-ios"), "U1"],
    ], calls
  end

  # The build takes the folder as it was read, so one whose name starts
  # with a dash reaches it.
  def test_run_hands_the_build_a_folder_that_starts_with_a_dash
    _, _, calls = run_command(["--out=-x", @program])

    assert_equal [:build, built_from("-x", @program)], calls.first
  end

  # Without a PATH, run runs the app's own program, from the folder it
  # runs in.
  def test_run_without_a_path_runs_the_apps_program
    File.write(File.join(@dir, "main.rb"), "puts 2\n")
    _, _, calls = Dir.chdir(@dir) { run_command([], phone: ANDROID) }

    assert_equal [:build, built_from("dist/test", ".")], calls.first
    assert_equal "android", calls.last[1]
  end

  def built_from(out, path) = Fledge::CLI::Build::Options.new(out:, path:)

  def test_run_exits_with_the_programs_status
    assert_equal 1, run_command([@program], phone: ANDROID, status: 1).first
    assert_equal 42, run_command([@program], phone: ANDROID, status: 42).first
  end

  def test_a_status_a_shell_cannot_report_is_a_failure
    assert_equal 1, run_command([@program], status: 256).first, "256 would reach a shell as 0"
    assert_equal 1, run_command([@program], status: -1).first
  end

  def test_a_failed_build_runs_nothing
    status, _, calls = run_command([@program], built: 1)

    assert_equal 1, status
    assert_equal [:build], calls.map(&:first)
  end

  def test_a_failure_to_run_says_so_naming_the_command
    err = StringIO.new
    run = -> (*) { raise Fledge::Error, "No Simulator is booted." }
    status = Run.new(out: StringIO.new, err:, phone: IOS, build: -> (_, printed) { printed.puts(@dir) || 0 }, run:, host: MAC).call([@program])

    assert_equal 1, status
    assert_equal "fledge ios run: No Simulator is booted.\n", err.string
  end

  def test_an_ios_run_on_a_computer_without_xcode_says_so_before_anything_is_built
    err = StringIO.new
    build = -> (*) { flunk "nothing is built" }

    status = Run.new(out: StringIO.new, err:, phone: IOS, build:, host: Gem::Platform.new("x86_64-linux")).call([@program])

    assert_equal [
      1,
      "fledge ios run: An iOS app is built with Xcode, which runs only on macOS, and this computer is x86_64-linux. " \
        "Build it on arm64-darwin.\n",
], [status, err.string]
  end

  def test_a_missing_program_says_so_before_anything_is_built
    status, err, calls = run_command([File.join(@dir, "test", "nothing.rb")], phone: ANDROID)

    assert_equal 1, status
    assert_match(/\Afledge android run: .*nothing\.rb does not exist/, err)
    assert_empty calls
  end
end
