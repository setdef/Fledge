# frozen_string_literal: true

require "open3"
require_relative "../test_helper"
require_relative "../support/assembly"

# The status of a package's command that can't start its app, which a script
# has to tell from every status of the app's: 127 when the app isn't there,
# and 126 when it is there and can't be run, as env has it in POSIX.
class PackageStartFailureTest < Minitest::Test
  include AssemblyHelpers

  PYTHON = Gem.win_platform? ? "python" : "python3"

  def setup
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # Writes +source+ to +path+, under the test's folder, and returns its path.
  def write(path, source, mode: 0o755)
    file = File.join(@dir, path)
    FileUtils.mkdir_p(File.dirname(file))
    File.write(file, source, perm: mode)
    file
  end

  # The status and standard error of +command+, whose standard error is the
  # command's own words and nothing else.
  def failure(*command)
    out, error, status = Open3.capture3(*command)

    assert_empty out
    [status.exitstatus, error]
  end

  def gems_command
    program = Fledge::App::Program.new(name: "alibi", entry: "main.rb", identity: nil, command: nil)
    write("gem/bin/alibi", Fledge::Packages::RubyStarter.new(program, Fledge::Platform.local, "../libexec").source)
  end

  def gems_app = File.join(@dir, "gem", "libexec", Fledge::Platform.local.executable("alibi"))

  def test_a_gems_command_exits_with_127_when_the_app_is_not_there
    status, error = failure(RbConfig.ruby, gems_command)

    assert_equal [127, 1], [status, error.lines.size], error
    assert_match(/\Aalibi: the app isn't there: .*libexec.alibi.*\. Install it again\.\n\z/, error)
  end

  def test_a_gems_command_exits_with_126_when_the_app_can_not_be_run
    FileUtils.mkdir_p(gems_app)

    status, error = failure(RbConfig.ruby, gems_command)

    assert_equal [126, 1], [status, error.lines.size], error
    assert_match(/\Aalibi: can't start the app: .*Install it again\.\n\z/, error)
  end

  # Ruby hands a file that isn't a program to /bin/sh, which runs an empty
  # one and succeeds.
  def test_a_gems_command_exits_with_126_when_the_apps_program_is_empty
    write("gem/libexec/#{Fledge::Platform.local.executable('alibi')}", "")

    assert_equal 126, failure(RbConfig.ruby, gems_command).first
  end

  # What Linux says of a program built for the other C library is that there
  # is no such file, though there is: its loader is what's missing.
  def test_a_gems_command_exits_with_126_when_the_apps_loader_is_not_there
    unix!
    write("gem/libexec/alibi", "#!/nonexistent\n")

    status, error = failure(RbConfig.ruby, gems_command)

    assert_equal [126, 1], [status, error.lines.size], error
  end

  def wheels_command
    write("bin/alibi", Fledge::Packages::ShellStarter.new("app", "alibi").source)
  end

  def test_a_wheels_command_exits_with_127_when_the_app_is_not_there
    unix!

    status, error = failure(wheels_command)

    assert_equal [127, 1], [status, error.lines.size], error
    assert_match(/\Aalibi: the app isn't there: .*lib.app.alibi\. Install it again\.\n\z/, error)
  end

  def test_a_wheels_command_exits_with_126_when_the_app_can_not_be_run
    unix!
    {
"a folder" => -> { FileUtils.mkdir_p(File.join(@dir, "lib", "app", "alibi")) },
"not executable" => -> { write("lib/app/alibi", "#!/bin/sh\n", mode: 0o644) },
"empty" => -> { write("lib/app/alibi", "") },
}.each do |case_name, make|
      FileUtils.rm_rf(File.join(@dir, "lib"))
      make.call

      status, error = failure(wheels_command)

      assert_equal [126, 1], [status, error.lines.size], "#{case_name}: #{error}"
      assert_match(/\Aalibi: can't start the app: /, error, case_name)
    end
  end

  # The shell says first what it couldn't do.
  def test_a_wheels_command_exits_with_126_when_the_shell_can_not_start_the_app
    unix!
    write("lib/app/alibi", "#!/nonexistent\n")

    status, error = failure(wheels_command)

    assert_equal 126, status, error
  end

  # The module pip's program for a command calls, on Windows.
  def windows_wheels_command
    write("fledge_app_alibi/__init__.py", Fledge::Packages::PythonStarter.new(["alibi.exe"]).source)
    [PYTHON, "-B", "-c", "import sys; sys.path.insert(0, sys.argv.pop(1)); import fledge_app_alibi; fledge_app_alibi.run_0()", @dir]
  end

  def test_a_windows_wheels_command_exits_with_127_when_the_app_is_not_there
    status, error = failure(*windows_wheels_command)

    assert_equal [127, 1], [status, error.lines.size], error
    assert_match(/\Aalibi: the app isn't there: .*alibi\.exe\. Install it again\.\r?\n\z/, error)
  end

  def test_a_windows_wheels_command_exits_with_126_when_the_app_can_not_be_run
    FileUtils.mkdir_p(File.join(@dir, "fledge_app_alibi", "libexec", "alibi.exe"))

    status, error = failure(*windows_wheels_command)

    assert_equal [126, 1], [status, error.lines.size], error
    assert_match(/\Aalibi: can't start the app: /, error)
  end

  def npm_command
    names = %w[darwin-arm64 linux-x64 linux-arm64 linux-x64-musl linux-arm64-musl win32-x64 win32-arm64]
    write("bin/alibi.js", Fledge::Packages::NodeStarter.new("alibi", "alibi", names.to_h { |name| [name, "alibi-#{name}"] }).source)
  end

  # The package of this computer's platform, holding no app yet.
  def platforms_package
    npm = Fledge::Packages::Npm::NodePlatform.of(Fledge::Platform.local)
    write("node_modules/alibi-#{npm}/package.json", "{}\n")
    File.join(@dir, "node_modules", "alibi-#{npm}", "app", Fledge::Platform.local.executable("alibi"))
  end

  # Node with +script+ run first, to stand for another Node.
  def node(script = "")
    ["node", "--require", write("other.js", script)]
  end

  # A Node that waits for the app, as one without process.execve does.
  WAITS = "delete process.execve;\n"

  def test_an_npm_packages_command_exits_with_127_when_the_platforms_package_is_not_there
    status, error = failure("node", npm_command)

    assert_equal [127, 1], [status, error.lines.size], error
    assert_match(/\Aalibi: the package alibi-\S+ isn't installed\./, error)
  end

  def test_an_npm_packages_command_exits_with_127_when_there_is_no_build_for_the_platform
    other = "Object.defineProperty(process, \"platform\", { value: \"sunos\" });\n"

    status, error = failure(*node(other), npm_command)

    assert_equal [127, 1], [status, error.lines.size], error
  end

  def test_an_npm_packages_command_exits_with_127_when_the_platforms_package_holds_no_app
    platforms_package

    status, error = failure("node", npm_command)

    assert_equal [127, 1], [status, error.lines.size], error
    assert_match(/\Aalibi: the app isn't there: .*alibi.*\. Install it again\.\n\z/, error)
  end

  # Node before 26.1 aborts when execve fails, so the script has to see
  # these before it calls it.
  def test_an_npm_packages_command_exits_with_126_without_calling_execve_on_what_can_not_be_run
    unix!
    aborts = "process.execve = () => process.abort();\n"
    {
"a folder" => -> { FileUtils.mkdir_p(platforms_package) },
"not executable" => -> { File.write(platforms_package, "#!/bin/sh\n", perm: 0o644) },
"empty" => -> { File.write(platforms_package, "", perm: 0o755) },
}.each do |case_name, make|
      FileUtils.rm_rf(File.join(@dir, "node_modules"))
      platforms_package
      FileUtils.mkdir_p(File.dirname(platforms_package))
      make.call

      status, error = failure(*node(aborts), npm_command)

      assert_equal [126, 1], [status, error.lines.size], "#{case_name}: #{error}"
      assert_match(/\Aalibi: can't start the app: /, error, case_name)
    end
  end

  def test_an_npm_packages_command_exits_with_126_when_execve_fails
    unix!
    program = platforms_package
    FileUtils.mkdir_p(File.dirname(program))
    File.write(program, "#!/bin/sh\n", perm: 0o755)
    fails = "process.execve = () => { throw Object.assign(new Error(\"no loader\"), { code: \"ENOENT\" }); };\n"

    status, error = failure(*node(fails), npm_command)

    assert_equal [126, 1], [status, error.lines.size], error
    assert_match(/\Aalibi: can't start the app: .*\(ENOENT\)/, error)
  end

  # Node reports a program it can't spawn now with an event, now by
  # throwing, by what the system says.
  def test_an_npm_packages_command_that_waits_exits_with_126_when_spawn_has_an_error_event
    unix!
    program = platforms_package
    FileUtils.mkdir_p(File.dirname(program))
    File.write(program, "#!/nonexistent\n", perm: 0o755)

    status, error = failure(*node(WAITS), npm_command)

    assert_equal [126, 1], [status, error.lines.size], error
    assert_match(/\Aalibi: can't start the app: .*\(ENOENT\)/, error)
  end

  def test_an_npm_packages_command_that_waits_exits_with_126_when_spawn_throws
    program = platforms_package
    FileUtils.mkdir_p(File.dirname(program))
    File.write(program, "no program\n", perm: 0o755)
    throws = "#{WAITS}require(\"node:child_process\").spawn = () => { throw Object.assign(new Error(), { code: \"ENOEXEC\" }); };\n"

    status, error = failure(*node(throws), npm_command)

    assert_equal [126, 1], [status, error.lines.size], error
    assert_match(/\Aalibi: can't start the app: .*\(ENOEXEC\)/, error)
  end

  def test_an_app_that_starts_gives_the_command_its_status
    unix!
    program = platforms_package
    FileUtils.mkdir_p(File.dirname(program))
    File.write(program, "#!/bin/sh\nexit 126\n", perm: 0o755)
    write("gem/libexec/alibi", "#!/bin/sh\nexit 127\n")
    write("lib/app/alibi", "#!/bin/sh\nexit 126\n")

    statuses = [["node", npm_command], node(WAITS) + [npm_command], [RbConfig.ruby, gems_command], [wheels_command]]
      .map { |command| failure(*command) }

    assert_equal [[126, ""], [126, ""], [127, ""], [126, ""]], statuses
  end
end
