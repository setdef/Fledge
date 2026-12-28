# frozen_string_literal: true

require "open3"
require "securerandom"
require_relative "../test_helper"
require_relative "../support/release_server"
require_relative "../support/stand_in_program"
require "fledge/install_scripts"

# install.ps1, run by Windows PowerShell, and by InstallPwshTest by
# PowerShell 7, with a folder of its own for
# LOCALAPPDATA and a registry key of its own in place of the one that has the
# person's Path, on releases that a server on this computer has.
class InstallPs1Test < Minitest::Test
  LOCAL = Fledge::Platform.local
  OPTIONS = %w[-NoProfile -NonInteractive -ExecutionPolicy Bypass].freeze

  # The PowerShell that runs the script.
  def shell = "powershell"

  def setup
    skip "install.ps1 is for Windows" unless Gem.win_platform?
    @dir = Fledge::LongPath.of(Dir.mktmpdir)
    @local = File.join(@dir, "Local")
    FileUtils.mkdir_p([@local, File.join(@dir, "tmp")])
    @key = "Software\\FledgeInstallTest-#{SecureRandom.hex(8)}"
    powershell("$k = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('#{@key}'); $k.SetValue('Path', '%USERPROFILE%\\bin;C:\\kept', 'ExpandString')")
    @server = ReleaseServer.new
    serve
  end

  def teardown
    return unless @dir

    @server.stop
    powershell("[Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree('#{@key}', $false)")
    FileUtils.rm_rf(@dir)
  end

  def windows(path) = path.tr("/", "\\")

  # The standard output, standard error, and status of the PowerShell +command+.
  def capture(command, path: [], **others)
    environment = {
"LOCALAPPDATA" => windows(@local),
"TEMP" => windows(File.join(@dir, "tmp")),
"TMP" => windows(File.join(@dir, "tmp")),
"Path" => [*path, "C:\\Windows\\System32", "C:\\Windows", "C:\\Windows\\System32\\WindowsPowerShell\\v1.0"].join(";"),
"RUBYOPT" => nil,
"RUBYLIB" => nil,
"BUNDLE_GEMFILE" => nil,
# Each PowerShell finds its own modules.
"PSModulePath" => nil,
**others.transform_keys(&:to_s),
}
    out, err, status = Open3.capture3(environment, shell, *OPTIONS, "-Command", "[Console]::OutputEncoding = [Text.Encoding]::UTF8; #{command}", chdir: @dir)
    [out.force_encoding(Encoding::UTF_8).gsub("\r\n", "\n"), err.force_encoding(Encoding::UTF_8).scrub.gsub("\r\n", "\n"), status.exitstatus]
  end

  def powershell(command, **)
    out, err, status = capture(command, **)
    assert_equal ["", 0], [err, status], out
    out
  end

  def app(kdl = "name \"greet\"\n")
    root = File.join(@dir, "project")
    FileUtils.mkdir_p(root)
    File.write(File.join(root, "main.rb"), "")
    File.write(File.join(root, "fledge.kdl"), kdl)
    Fledge::App.at(root)
  end

  def text(app = self.app, platforms: [LOCAL.name])
    Fledge::InstallScripts.new(app, LOCAL, platforms).text("install.ps1", releases: @server.releases, environment: @key)
  end

  def serve(text = self.text) = @server.file("script", "install.ps1", text)

  def script = "#{@server.releases}/download/script/install.ps1"

  # Runs the script as the line that a developer gives does, or with +words+.
  def run_script(words = nil, **)
    capture(words ? "& ([scriptblock]::Create((irm #{script}))) #{words}" : "irm #{script} | iex", **)
  end

  def install(words = nil, **)
    out, err, status = run_script(words, **)
    assert_equal ["", 0], [err, status], out
    assert_empty Dir.children(File.join(@dir, "tmp"))
    out
  end

  # What a run that has to fail says.
  def refusal(words = nil, **)
    out, err, status = run_script(words, **)
    assert_equal 1, status, out + err
    assert_empty Dir.children(File.join(@dir, "tmp"))
    out + err
  end

  # An archive whose programs say their names and +version+, with +ruby+ for
  # its Ruby's source.
  def archive(version, app: self.app, ruby: "", programs: { app.name => "puts [#{app.name.inspect}, #{version.inspect}, *ARGV].join(' ')" })
    folder = File.join(Dir.mktmpdir("archive", @dir), "#{app.name}-#{LOCAL}")
    programs.each { |name, source| StandInProgram.write(File.join(folder, "#{name}.exe"), source) }
    StandInProgram.write(File.join(folder, "ruby/bin/ruby.exe"), ruby)
    File.write(File.join(folder, "fledge.cfg"), Fledge::Assembly.launch_config(app))
    Fledge::Archive.pack(folder, to: "#{folder}.zip")
  end

  def publish(version, **) = @server.publish("v#{version}", archive(version, **))

  def root = File.join(@local, "Programs/greet")

  def current = windows(File.join(root, "current"))

  # The Path in the registry key, as it is written there, with its kind.
  def registered
    powershell("$k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('#{@key}'); $k.GetValue('Path', '', 'DoNotExpandEnvironmentNames'); $k.GetValueKind('Path')").lines(chomp: true)
  end

  # What a new terminal's +line+ prints, whose Path is the registry's.
  def in_a_new_terminal(line) = powershell(line, path: [registered.first])

  def files = Dir.glob("**/*", File::FNM_DOTMATCH, base: @local).select { |path| File.file?(File.join(@local, path)) }

  def line_after(heading, out)
    lines = out.lines(chomp: true)
    lines.fetch(lines.index { |line| line.match?(heading) } + 1).strip
  end

  def test_it_installs_the_newest_release_and_a_new_terminal_finds_the_command
    publish("1.2.3")

    out = install

    assert_equal "greet 1.2.3 Ada Lovelace\n", in_a_new_terminal("greet Ada 'Lovelace'")
    assert_equal ["#{current};%USERPROFILE%\\bin;C:\\kept", "ExpandString"], registered
    assert_includes out, "Downloading #{@server.releases}/download/v1.2.3/greet-#{LOCAL}.zip\n"
    assert_includes out, "Putting the app in #{windows(root)}\nInstalled greet 1.2.3.\nPutting #{current} on your user Path\n"
    assert_equal "greet 1.2.3 now\n", powershell("irm #{script} | iex *> $null; greet now"), "the terminal that ran it finds the command too"
  end

  # The lines for the terminals that were open before.
  def test_a_terminal_that_was_open_before_gets_the_line_that_puts_it_right
    publish("1.2.3")

    out = install
    one, other = out.lines(chomp: true).drop_while { |line| !line.include?("In a terminal that was open before") }[1, 2].map(&:strip)

    assert_equal "greet 1.2.3\n", powershell("#{one}; greet")
    batch = File.join(@dir, "line.cmd")
    File.binwrite(batch, "@echo off\r\n#{other}\r\ngreet cmd\r\n")
    assert_equal "greet 1.2.3 cmd\n", powershell("cmd /c '#{windows(batch)}'")
  end

  def test_the_last_line_takes_all_of_it_away
    publish("1.2.3")

    out = install
    assert_equal line_after(/\ATo remove greet, run:\z/, out), out.lines.last.strip

    assert_equal "Removed greet.\n", powershell(out.lines.last)
    assert_empty files
    refute_path_exists root
    assert_equal ["%USERPROFILE%\\bin;C:\\kept", "ExpandString"], registered
  end

  def test_running_it_again_upgrades_the_app
    publish("1.2.3")
    install
    publish("1.3.0")

    out = install

    assert_match(/^Installing greet 1\.3\.0 for Windows on (?:x64|ARM64)\.$/, out)
    assert_equal "greet 1.3.0\n", in_a_new_terminal("greet")
    assert_equal 2, Dir.glob("*/", base: root).size, "the version and the junction to it"
    refute_includes out, "on your user Path"
    assert_equal "#{current};%USERPROFILE%\\bin;C:\\kept", registered.first
  end

  def test_running_it_again_on_the_newest_downloads_no_archive
    publish("1.2.3")
    install
    before = @server.requests.size

    assert_includes install, "is installed already, in #{windows(root)}\n"
    refute(@server.requests.drop(before).any? { |path| path.end_with?(".zip") })
  end

  def test_an_app_that_runs_is_not_upgraded_or_removed_under_it
    publish("1.2.3", programs: { "greet" => "$stdout.sync = true; puts 'ready'; sleep" })
    removal = install.lines.last
    publish("1.3.0")
    running = IO.popen([File.join(root, "current/greet.exe")])
    assert_equal "ready", running.gets.to_s.strip

    assert_match(/greet\.exe is running\. Close it, and run the script again\.\n.*The greet that you had is still installed\./m, refusal)
    assert_match(/greet wasn't removed, because greet\.exe is running\./, capture(removal)[1])
    assert_path_exists File.join(root, "current/greet.exe")
  ensure
    if running
      system("taskkill", "/F", "/T", "/PID", running.pid.to_s, out: File::NULL, err: File::NULL)
      running.close
    end
  end

  # Each way that a release can be wrong, with what the script says of it.
  def broken_releases
    name = "greet-#{LOCAL}.zip"
    {
      "cut short" => [
        /(?:isn't the one that the release has a checksum for|The script couldn't download)/,
        lambda {
          publish("2.0.0")
          @server.file("v2.0.0", name, answer: [200, { "Content-Length" => "100000" }, "PK"])
        },
],
      "another file" => [
        /isn't the one that the release has a checksum for/,
        lambda {
          publish("2.0.0")
          @server.file("v2.0.0", name, "x")
        },
],
      "a sign-in page" => [
        /isn't a checksum\./,
        lambda {
          publish("2.0.0")
          @server.file("v2.0.0", "#{name}.sha256", "<html>")
        },
],
      "no build" => [/The newest release of greet, v2\.0\.0, has no build for Windows on /, -> { @server.newest("v2.0.0") }],
      "a server's failure" => [
        /The script couldn't download .*501/,
        lambda {
          publish("2.0.0")
          @server.file("v2.0.0", "#{name}.sha256", answer: [501, {}, ""])
        },
],
      "no program" => [/has no program named greet\.exe\./, -> { publish("2.0.0", programs: {}) }],
      "a Ruby that doesn't start" => [/greet doesn't start on this computer: .*no such DLL/m, -> { publish("2.0.0", ruby: "warn 'no such DLL'; exit 3") }],
    }
  end

  def test_a_release_that_can_not_be_installed_leaves_nothing
    broken_releases.each do |what, (message, publish)|
      @server.withdraw("v2.0.0")
      publish.call

      out = refusal

      assert_match(message, out, what)
      assert_match(/greet wasn't installed\./, out, what)
      assert_empty files, what
      refute_path_exists root, what
      assert_equal "%USERPROFILE%\\bin;C:\\kept", registered.first, what
    end
  end

  def test_a_failed_upgrade_leaves_the_version_that_was_there
    publish("1.2.3")
    install
    before = files
    broken_releases.each do |what, (message, publish)|
      @server.withdraw("v2.0.0")
      publish.call

      out = refusal

      assert_match(message, out, what)
      assert_match(/The greet that you had is still installed\./, out, what)
      assert_equal before, files, what
      assert_equal "greet 1.2.3\n", in_a_new_terminal("greet"), what
    end
  end

  def test_a_script_that_arrives_in_part_does_nothing
    publish("1.2.3")
    whole = text
    # All but the last character that isn't blank.
    last = whole.rstrip.bytesize - 1
    lengths = [*0.step(last, 97), *((last - 60)..last)]
    File.binwrite(File.join(@dir, "install.ps1"), whole)

    powershell("$text = [IO.File]::ReadAllText('#{windows(@dir)}\\install.ps1'); " \
      "foreach ($length in #{lengths.join(',')}) { try { iex $text.Substring(0, $length) *> $null } catch { } }; exit 0")

    assert_empty [@server.requests, files].flatten
  end

  # What a person has set in the session that runs the script stays. Any
  # program that runs in it sets LASTEXITCODE.
  def test_it_changes_nothing_in_the_session_but_the_path
    publish("1.2.3")

    out = powershell("$Version = 'mine'; $name = 'mine'; $before = @(Get-Variable | ForEach-Object Name); $functions = @(Get-ChildItem function:).Count; " \
      "irm #{script} | iex *> $null; $after = @(Get-Variable | ForEach-Object Name); " \
      "\"$Version $name $ErrorActionPreference $ProgressPreference $(@(Get-ChildItem function:).Count - $functions)\"; $after | Where-Object { $before -notcontains $_ }")

    assert_equal ["mine mine Continue Continue 0"], out.lines(chomp: true) - %w[before functions LASTEXITCODE]
  end

  def test_a_person_can_ask_for_one_version
    publish("1.2.3")
    publish("1.3.0")

    install("-Version 1.2.3")
    assert_equal "greet 1.2.3\n", in_a_new_terminal("greet")
    install
    install("-Version v1.2.3")

    assert_equal "greet 1.2.3\n", in_a_new_terminal("greet")
    assert_match(/greet has no release 9\.9 with a build for Windows on /, refusal("-Version 9.9"))
    assert_match(%r{v\.\./x can't be a version of greet\.}, refusal("-Version ../x"))
    file = File.join(@dir, "install.ps1")
    File.binwrite(file, text)
    install
    assert_match(/Installed greet 1\.2\.3\./, powershell("& '#{shell}' -NoProfile -ExecutionPolicy Bypass -File '#{windows(file)}' -Version 1.2.3"))
  end

  def test_a_person_can_ask_for_another_folder
    publish("1.2.3")
    folder = File.join(@dir, "it's [my] apps")

    out = install("-InstallDir '#{windows(folder).gsub("'", "''")}'")

    assert_equal "greet 1.2.3\n", in_a_new_terminal("greet")
    refute_path_exists root
    assert_includes install("-InstallDir '#{windows(folder).gsub("'", "''")}'"), "is installed already"
    powershell(out.lines.last)
    refute_path_exists folder
    assert_equal "%USERPROFILE%\\bin;C:\\kept", registered.first
  end

  def test_it_leaves_what_it_did_not_put_there
    publish("1.2.3")
    FileUtils.mkdir_p(root)
    File.write(File.join(root, "notes"), "")

    assert_match(/#{Regexp.escape(windows(root))} is there already, and this script didn't put it there\./, refusal)
    FileUtils.rm(File.join(root, "notes"))
    install
    serve(text.gsub("/example/greet/", "/other/greet/"))
    assert_match(%r{has another program in it: greet, which install\.ps1 installed from \S+/example/greet/releases}, refusal)
  end

  def test_it_says_when_another_installer_has_a_command_of_the_name
    publish("1.2.3")
    elsewhere = File.join(@dir, "elsewhere")
    FileUtils.mkdir_p(elsewhere)
    File.write(File.join(elsewhere, "greet.cmd"), "")

    assert_includes install(path: [windows(elsewhere)]), "Another greet is at #{windows(elsewhere)}\\greet.cmd. A new terminal finds this one first.\n"
    powershell("$k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('#{@key}', $true); $k.SetValue('Path', '#{windows(elsewhere)};' + $k.GetValue('Path'))")
    assert_includes install, "Another greet is at #{windows(elsewhere)}\\greet.cmd, and a new terminal finds that one first. Remove the one you don't want.\n"
  end

  def test_a_program_of_another_name_starts_by_its_command
    app = self.app("packages { rubygems \"greet-cli\" }\n")
    source = "puts 'hello'"
    publish("1.2.3", app:, programs: { app.name => source, "greet-cli" => source })
    serve(text(app))

    install

    assert_equal "hello\n", in_a_new_terminal("greet-cli")
  end

  def test_a_computer_that_the_app_has_no_build_for_gets_nothing
    other = (Fledge::Platform.names.grep(/mingw/) - [LOCAL.name]).fetch(0)
    serve(text.sub(/^\$platforms = '[^']*'/, "$platforms = '#{other}'"))
    assert_match(/greet has no build for Windows on \w+, which this computer has\.\s+It has builds for these platforms: #{other}/, refusal)
    serve(text.sub(/^\$oldestWindows = \d+/, "$oldestWindows = 99999"))
    assert_match(/greet needs Windows 11, build 99999, or newer, and this computer has build \d+\./, refusal)
    assert_equal [], files
  end

  def test_a_failed_run_of_the_file_ends_with_a_failure_status
    file = File.join(@dir, "install.ps1")
    File.binwrite(file, text)

    out, err, = capture("& '#{shell}' -NoProfile -ExecutionPolicy Bypass -File '#{windows(file)}'; \"status $LASTEXITCODE\"")

    assert_includes out, "status 1", err
  end

  def test_iex_in_a_function_that_has_arguments_installs
    publish("1.2.3")

    powershell("function f { irm #{script} | iex }; f setup *> $null")

    assert_equal "greet 1.2.3\n", in_a_new_terminal("greet")
  end

  def test_a_zip_that_does_not_unpack_gets_advice_to_take_a_shorter_folder
    name = "greet-#{LOCAL}.zip"
    @server.file("v1.0.0", name, "not a zip")
    @server.file("v1.0.0", "#{name}.sha256", "#{Digest::SHA256.hexdigest('not a zip')}  #{name}\n")
    @server.newest("v1.0.0")

    assert_includes refusal, "such as -InstallDir C:\\greet\n"
  end

  # A virus scanner, say, can hold a file of the version that didn't start.
  def test_it_asks_nothing_when_a_file_of_a_failed_version_is_held_open
    ready, go = %w[ready go].map { |name| File.join(@dir, name) }
    publish("1.2.3", ruby: "File.write(#{ready.dump}, __dir__); sleep 0.05 until File.exist?(#{go.dump}); warn 'no such DLL'; exit 3")
    running = Thread.new { refusal }
    sleep 0.05 until File.exist?(ready) || !running.alive?
    holding = File.open(File.join(File.read(ready), "held"), "w")
    File.write(go, "")

    out = running.value

    assert_match(/greet doesn't start on this computer: .*no such DLL.*greet wasn't installed\./m, out)
    refute_match(/NonInteractive/, out)
  ensure
    holding&.close
  end

  def test_it_explains_itself_and_refuses_what_it_does_not_know
    out = install("-Help")
    assert_match(/\AInstalls greet, or upgrades it, from \S+\n\nUsage: install\.ps1 \[-Version VERSION\] \[-InstallDir FOLDER\]\n/, out)
    assert_operator out.lines.reject { |line| line.include?("://") }.map { |line| line.chomp.size }.max, :<=, 80
    assert_match(/Verison/, refusal("-Verison 1.2.3"))
    assert_equal [[], []], [files, @server.requests.grep(/latest/)]
  end
end

# The same, by PowerShell 7, where the computer has it: mise.toml pins it on
# Windows.
class InstallPwshTest < InstallPs1Test
  PWSH = ENV.fetch("PATH").split(File::PATH_SEPARATOR).map { |path| File.join(path.tr("\\", "/"), "pwsh.exe") }.find { |file| File.file?(file) }

  def setup
    skip "this computer has no PowerShell 7" if Gem.win_platform? && !PWSH
    super
  end

  def shell = PWSH.tr("/", "\\")

  def test_the_shell_is_powershell_7
    assert_equal "7\n", powershell("$PSVersionTable.PSVersion.Major")
  end
end
