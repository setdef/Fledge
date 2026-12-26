# frozen_string_literal: true

require_relative "test_helper"
require "stringio"
require "tmpdir"
require "fledge/cli"

# The fledge executable's argument handling, through real output
# streams: what each line does, by the usage spec, and what a mistake
# says. test/command_line_test.rb covers the pages and what the spec
# holds, and test/integration/exe_test.rb runs the executable itself.
class CLITest < Minitest::Test
  # Runs the CLI with +argv+ and returns its standard output, standard
  # error, and exit status.
  def fledge(*argv)
    out = StringIO.new
    err = StringIO.new
    status = Fledge::CLI.new(out:, err:).call(argv)
    [out.string, err.string, status]
  end

  def page(*path, long: false) = "#{Fledge::CLI::CommandLine.new.help(path, long:).chomp}\n"

  BUILD_USAGE = "Usage: fledge build [FLAGS] [path]\nTry 'fledge build --help'.\n"

  USAGE = "Usage: fledge build [FLAGS] [path]\n" \
    "       fledge vendor [--prune] [path]\n" \
    "       fledge bundle [args]…\n" \
    "       fledge ios project [-o --out <dir>] [path]\n" \
    "       fledge ios vendor [--prune] [path]\n" \
    "       fledge ios run [-o --out <dir>] [-d --device <udid>] [path]\n" \
    "       fledge android project [-o --out <dir>] [path]\n" \
    "       fledge android run [-o --out <dir>] [-d --device <serial>] [path]\n" \
    "Try 'fledge --help'.\n"

  # -h is the short page and --help the long one, as clap gives them.
  def test_the_help_flags_print_the_short_and_the_long_page
    { "-h" => false, "--help" => true }.each do |flag, long|
      out, err, status = fledge("build", flag)

      assert_equal [0, "", page("build", long:)], [status, err, out], flag
    end
  end

  def test_the_help_command_prints_the_long_page_of_the_command_it_names
    assert_equal [page(long: true), "", 0], fledge("help")
    assert_equal [page("build", long: true), "", 0], fledge("help", "build")
    assert_equal [page("ios", "run", long: true), "", 0], fledge("help", "ios", "run")
  end

  # Help wins wherever it is asked for before --, whatever else the
  # command line holds (clig.dev, "Help").
  def test_help_wins_over_a_mistake
    {
      %w[build -o dist -h] => ["build"],
      %w[build --nope -h] => ["build"],
      %w[build --out -h] => ["build"],
      %w[frobnicate -h] => [],
      %w[--frobnicate -h] => [],
      %w[ios run a b -h] => %w[ios run],
    }.each do |argv, path|
      out, err, status = fledge(*argv)

      assert_equal [0, "", page(*path)], [status, err, out], argv.inspect
    end
  end

  def test_help_after_two_dashes_is_the_path
    _, err, status = fledge("build", "--", "--help")

    assert_equal 1, status
    assert_equal "fledge build: --help does not exist. Build the program you run, such as exe/my_app or main.rb.\n", err
  end

  # -V, as Usage and clap give a command line, which leaves -v free for
  # verbose (clig.dev, "Arguments and flags").
  def test_version_flags_print_the_version
    %w[--version -V].each do |flag|
      assert_equal ["fledge #{Fledge::VERSION}\n", "", 0], fledge(flag)
    end
  end

  # A bare fledge asked for nothing, so it shows the short help, as
  # clap's arg_required_else_help does: on standard error, with exit
  # status 2, a usage error's, so that a script that runs a bare fledge
  # by mistake fails.
  def test_no_arguments_print_the_short_help_to_standard_error_with_status_two
    assert_equal ["", page, 2], fledge
  end

  # The version is fledge's alone, so a command reads -V and --version as
  # options it does not have, as Usage gives them to the top level alone.
  def test_the_version_after_a_command_is_the_commands_usage_error
    %w[-V --version].each do |flag|
      assert_equal ["", "fledge build: unrecognized option '#{flag}'\n#{BUILD_USAGE}", 2], fledge("build", flag)
    end
  end

  def test_an_unknown_command_is_a_usage_error
    assert_equal ["", "fledge: 'frobnicate' is not a fledge command\n#{USAGE}", 2], fledge("frobnicate", "now")
  end

  # fledge reads neither -v nor -?: -V prints the version, and -h the
  # help.
  def test_an_unknown_option_is_a_usage_error
    %w[--frobnicate -x -v -?].each do |option|
      assert_equal ["", "fledge: unrecognized option '#{option}'\n#{USAGE}", 2], fledge(option)
    end
  end

  # A short flag with its value attached is refused, so that an unknown
  # flag is (docs/contributors/design/interface.md, "Traps").
  def test_a_short_flag_with_its_value_attached_is_refused
    %w[-oDIR -o=DIR].each do |word|
      _, err, status = fledge("build", word)

      assert_equal 2, status, word
      assert_match(/\Afledge build: unrecognized option '#{word}'\n/, err)
    end
  end

  # A platform is given by its name after --target, so the -t of Fledge
  # 0.0.1.pre.7 is a usage error that says what to write.
  def test_the_short_form_of_target_is_a_usage_error_that_says_what_to_write
    out, err, status = fledge("build", "-t", "x86_64-linux", "examples/hello")

    assert_equal [2, ""], [status, out]
    assert_equal "fledge build: -t is gone: write --target PLATFORM.\n#{BUILD_USAGE}", err
  end

  def test_a_build_that_fails_exits_with_status_one_and_no_usage
    Dir.mktmpdir do |dir|
      out, err, status = fledge("build", dir)

      assert_equal 1, status
      assert_empty out
      assert_equal "fledge build: #{dir} is a folder with no main.rb, and its project names no one program to ship. " \
        "Build the program you run, such as fledge build #{File.join(dir, 'exe', 'my_app')}.\n", err
    end
  end

  def test_a_command_receives_what_its_line_takes_and_the_streams
    received = nil
    command = -> (values, out:, err:) do
      received = [values, out, err]
      7
    end
    out = StringIO.new
    err = StringIO.new

    status = Fledge::CLI.new(out:, err:, commands: { %w[build] => command }).call(%w[build --from app a])

    assert_equal 7, status
    assert_equal [{ "path" => "a", "out" => "dist", "from" => "app" }, out, err], received
  end

  # Every word after bundle is Bundler's, a request for help or the
  # version and a -- among them.
  def test_every_word_after_bundle_is_handed_on_as_it_is
    [[], %w[lock --add-platform ruby], %w[--help], %w[-h], %w[-V], %w[help lock], %w[exec ruby -- -h], ["", "--a=b", "-xy"]].each do |words|
      handed = []
      bundle = -> (given) do
        handed << given
        7
      end
      status = Fledge::CLI.new(out: StringIO.new, err: StringIO.new, handoffs: { %w[bundle] => bundle }).call(["bundle", *words])

      assert_equal [7, [words]], [status, handed], words.inspect
    end
  end

  def test_fledges_help_of_bundle_says_what_fledge_does
    assert_equal [page("bundle", long: true), "", 0], fledge("help", "bundle")
  end

  # What each refusal says, by the line it refuses: the first word at
  # fault is the one it names, and a word after -- is a PATH, not a flag.
  def test_each_mistake_says_what_is_wrong_and_what_to_write
    dash = "starts with a dash; write a value that starts with a dash as --out=VALUE"
    {
      %w[build -o] => "fledge build: -o needs a DIR",
      %w[build -o -x] => "fledge build: -o needs a DIR, but the next word, '-x', #{dash}",
      %w[build -o --] => "fledge build: -o needs a DIR, but the next word, '--', #{dash}",
      %w[build --out= -x] => "fledge build: --out needs a DIR",
      %w[build --out= a b] => "fledge build: --out needs a DIR",
      %w[build -o a-b --nope] => "fledge build: unrecognized option '--nope'",
      %w[build --nope -o -x] => "fledge build: unrecognized option '--nope'",
      %w[build a b -o -x] => "fledge build: takes one PATH, but got 'a' and 'b'",
      %w[build -- -o -x] => "fledge build: takes one PATH, but got '-o' and '-x'",
      %w[build -- -o --] => "fledge build: takes one PATH, but got '-o' and '--'",
      %w[build -- a -o] => "fledge build: takes one PATH, but got 'a' and '-o'",
      %w[build --target=x] => "fledge build: 'x' is not a platform Fledge has runtimes for. " \
        "Platforms: #{Fledge::Platform.names.join(', ')}.",
      %w[--sign x] => "fledge: unrecognized option '--sign'",
      %w[ios --sign x] => "fledge ios: '--sign' is not a fledge ios command: it takes project, vendor, or run",
      %w[ios -o v project] => "fledge ios: '-o' is not a fledge ios command: it takes project, vendor, or run",
      %w[ios] => "fledge ios: needs a command, project, vendor, or run, such as fledge ios project",
      %w[ios project --provisioning-profile p] => "fledge ios project: --provisioning-profile is for a Mac app; give a phone's app its profile in Xcode",
      %w[ios project --notarize p] => "fledge ios project: --notarize notarizes desktop apps; sign a phone's app with Xcode or Gradle",
      %w[ios run --sign x] => "fledge ios run: --sign signs desktop apps; sign a phone's app with Xcode or Gradle",
      %w[ios run --device= a] => "fledge ios run: --device needs a UDID",
      %w[build --notarize p --sign s --sign-command c] => "fledge build: --sign and --sign-command each sign the app; give one of them",
      %w[build --sign-command c --notarize p] => "fledge build: --notarize needs --sign IDENTITY, the Developer ID Application identity Apple notarizes",
    }.each do |argv, message|
      _, err, status = fledge(*argv)

      assert_equal ["#{message}\n", 2], [err.lines.first, status], argv.inspect
    end
  end

  # Each phone's commands run, and name themselves when they fail.
  def test_a_phones_commands_run_what_the_line_names
    Dir.mktmpdir do |dir|
      missing = File.join(dir, "nope")
      %w[ios android].product(%w[project run]).each do |phone, command|
        _, err, status = fledge(phone, command, missing)

        assert_equal 1, status, "#{phone} #{command}"
        assert err.start_with?("fledge #{phone} #{command}: #{missing} does not exist"), err
      end
    end
  end

  # A frozen ARGV-like Array raises FrozenError if the CLI shifts it.
  def test_the_callers_arguments_are_left_unchanged
    argv = %w[build --frobnicate].freeze

    status = Fledge::CLI.new(out: StringIO.new, err: StringIO.new).call(argv)

    assert_equal 2, status
    assert_equal %w[build --frobnicate], argv
  end

  def test_a_command_takes_no_request_for_help_in_its_own_arguments
    error = assert_raises(Fledge::UsageError) { Fledge::CLI::CommandLine.values_of(["build"], ["--help"]) }

    assert_equal ["takes no help or version here", "fledge build"], [error.message, error.command]
  end

  def test_a_usage_error_is_about_the_command_that_ran_unless_one_is_named
    assert_nil Fledge::UsageError.new("needs a PATH").command
  end
end
