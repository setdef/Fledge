# frozen_string_literal: true

require "open3"
require "shellwords"
require_relative "../test_helper"
require_relative "../support/release_server"
require_relative "../support/test_authority"
require "fledge/install_scripts"

# install.sh, run by this computer's shells with a home folder of its own, on
# releases that a server on this computer has. Its archives hold an app whose
# programs are shell scripts, so that any Unix can run them, and programs that
# stand in for uname and the rest say which system the script is on.
class InstallShTest < Minitest::Test
  LINUX = Fledge::Platform.find("x86_64-linux")
  PLATFORMS = %w[arm64-darwin x86_64-linux aarch64-linux].freeze
  # What the script runs, but for what tells it about the system.
  TOOLS = %w[sh tar gzip sed mktemp readlink sha256sum shasum perl cat grep tail tr ls mkdir rmdir rm mv ln env sleep].freeze

  def setup
    skip "install.sh is for macOS and Linux" if Gem.win_platform?
    @dir = File.realpath(Dir.mktmpdir)
    @home = File.join(@dir, "home")
    FileUtils.mkdir_p([@home, File.join(@dir, "tmp")])
    @server = ReleaseServer.new
    @tools = tools([*TOOLS, "curl"])
    # Alpine has wget alone.
    @tools = tools([*TOOLS, "wget"]) unless File.exist?(File.join(@tools, "curl"))
    system_is("Linux", "x86_64", glibc: "2.39")
  end

  def teardown
    return unless @dir

    @server.stop
    FileUtils.rm_rf(@dir)
  end

  # A folder of links to the +names+ that this computer has.
  def tools(names)
    folder = Dir.mktmpdir("tools", @dir)
    names.each do |name|
      found = ENV.fetch("PATH").split(":").map { |path| File.join(path, name) }.find { |path| File.file?(path) && File.executable?(path) }
      File.symlink(found, File.join(folder, name)) if found
    end
    folder
  end

  def tool(name, source)
    path = File.join(@tools, name)
    FileUtils.rm_f(path)
    File.write(path, "#!/bin/sh\n#{source}\n", perm: 0o755)
  end

  # Has uname, getconf, and sw_vers say that the system is this one.
  def system_is(kernel, processor, glibc: nil, bits: 64, macos: nil, arm: 0)
    tool("uname", "case $1 in -s) echo #{kernel} ;; -m) echo #{processor} ;; esac")
    tool("getconf", "case $1 in LONG_BIT) echo #{bits} ;; GNU_LIBC_VERSION) #{glibc ? "echo glibc #{glibc}" : 'exit 1'} ;; esac")
    tool("ldd", "exit 1")
    tool("sw_vers", "echo #{macos}")
    tool("sysctl", "echo #{arm}")
  end

  def app(kdl = "name \"greet\"\n", programs: [])
    root = File.join(@dir, "project")
    FileUtils.mkdir_p(File.join(root, "bin"))
    ["main.rb", *programs].each { |path| File.write(File.join(root, path), "") }
    File.write(File.join(root, "fledge.kdl"), kdl)
    Fledge::App.at(root)
  end

  def script(app = self.app, platforms: PLATFORMS)
    Fledge::InstallScripts.new(app, LINUX, platforms).text("install.sh", releases: @server.releases)
  end

  # An archive of +app+ for +platform+, whose programs say their names and
  # +version+, with +ruby+ for its Ruby's source.
  def archive(version, app: self.app, platform: "x86_64-linux", ruby: "exit 0", config: {}, programs: app.programs.map(&:name))
    folder = File.join(Dir.mktmpdir("archive", @dir), "#{app.name}-#{platform}")
    %w[app bin].each { |name| FileUtils.mkdir_p(File.join(folder, name)) }
    File.write(File.join(folder, "app/main.rb"), "")
    programs.each { |name| File.write(File.join(folder, name), "#!/bin/sh\necho #{name} #{version} \"$@\"\n", perm: 0o755) }
    %w[ruby gem bundle].each { |name| File.write(File.join(folder, "bin", name), "#!/bin/sh\n#{ruby}\n", perm: 0o755) }
    File.write(File.join(folder, "fledge.cfg"), Fledge::Assembly.launch_config(app, **config))
    Fledge::Archive.pack(folder, to: "#{folder}.tar.gz")
  end

  def publish(version, **) = @server.publish("v#{version}", archive(version, **))

  def environment(path: [], shell: "/bin/sh", **others)
    { "HOME" => @home, "PATH" => [*path, @tools].join(":"), "SHELL" => shell, "TMPDIR" => File.join(@dir, "tmp"), **others.transform_keys(&:to_s) }
  end

  # Runs +text+ as `curl | sh -s -- WORDS` does.
  def run_script(*words, text: script, shell: "sh", **)
    out, err, status = Open3.capture3(environment(**), shell, *(["-s", "--", *words] unless words.empty?), stdin_data: text, unsetenv_others: true, chdir: @dir)
    [out, err, status.exitstatus]
  end

  # What the script says on standard error before it asks a server for
  # anything.
  ANNOUNCED = /^(?:Looking for the newest release at|Downloading) .*\n/

  def install(*, **)
    out, err, status = run_script(*, **)
    assert_equal ["", 0], [err.gsub(ANNOUNCED, ""), status], out
    out
  end

  # The error of a run that has to fail and leave nothing it made.
  def refusal(*, code: 1, **)
    out, err, status = run_script(*, **)
    assert_equal code, status, out + err
    assert_empty Dir.children(File.join(@dir, "tmp"))
    err.gsub(ANNOUNCED, "")
  end

  # Every file under the home folder.
  def files = Dir.glob("**/*", File::FNM_DOTMATCH, base: @home).select { |path| File.symlink?(File.join(@home, path)) || File.file?(File.join(@home, path)) }

  def command(name = "greet") = File.join(@home, ".local/bin", name)

  def opt(name = "greet") = File.join(@home, ".local/opt", name)

  def versions(folder = opt) = Dir.glob("*/", base: folder).map { |name| name.delete_suffix("/") } - ["bin"]

  def bin = File.join(@home, ".local/bin")

  # What a command of the app's prints.
  def says(name = "greet") = IO.popen([command(name)], &:read)

  # The app of +programs+, each a command, listed in that order.
  def several(*programs, name: "alibi")
    paths = programs.to_h { |program| [program, "bin/#{program}"] }
    app("name #{name.inspect}\n#{paths.map { |program, path| "program #{path.inspect} name=#{program.inspect}\n" }.join}", programs: paths.values)
  end

  # Publishes +version+ of +app+, and returns its script.
  def release(version, app, **)
    publish(version, app:, **)
    script(app)
  end

  # The line that the output +out+ gives after the line +heading+.
  def line_after(heading, out)
    lines = out.lines(chomp: true)
    lines.fetch(lines.index { |line| line.match?(heading) } + 1).strip
  end

  def test_an_app_of_one_command_is_installed_under_its_name_and_of_several_under_the_apps
    install(text: release("1.0.0", several("greet")))
    assert_equal ["greet"], Dir.children(File.join(@home, ".local/opt"))
    system("sh", File.join(opt, "uninstall.sh"), out: File::NULL)

    install(text: release("1.0.0", several("greet", "greet-check")))

    assert_equal ["alibi"], Dir.children(File.join(@home, ".local/opt"))
  end

  def test_listing_the_programs_in_another_order_still_upgrades
    install(text: release("1.0.0", several("greet", "greet-check")))

    install(text: release("2.0.0", several("greet-check", "greet")))

    assert_equal ["greet 2.0.0\n", "greet-check 2.0.0\n"], [says, says("greet-check")]
    assert_equal [1, ["alibi"]], [versions(opt("alibi")).size, Dir.children(File.join(@home, ".local/opt"))]
  end

  # The app's folder changes its name with the number of its commands, and
  # with the name of an app's one command.
  def test_a_change_of_the_commands_still_upgrades
    [several("greet"), several("greet", "greet-check"), several("greet"), several("hello"), several("hello", "greet")].each.with_index(1) do |app, number|
      names = app.programs.map(&:name)

      install(text: release("#{number}.0.0", app))

      name = names.one? ? names.first : "alibi"
      assert_equal names.sort, Dir.children(bin).sort
      names.each { |command| assert_equal "#{command} #{number}.0.0\n", says(command) }
      assert_equal [[name], 1], [Dir.children(File.join(@home, ".local/opt")), versions(opt(name)).size], names
    end
  end

  # A person can keep a copy in a folder of their choosing.
  def test_it_leaves_a_copy_of_the_app_in_a_folder_that_a_person_named
    publish("1.0.0")
    install("--install-dir", opt("older"))

    install

    assert_equal "greet 1.0.0\n", IO.popen([File.join(opt("older"), "bin/greet")], &:read)
  end

  def test_a_change_of_capitals_in_the_repositorys_address_still_upgrades
    publish("1.0.0")
    install
    publish("1.1.0")
    capitals = script.sub("releases='#{@server.releases}'", "releases='#{@server.releases.sub('example/greet', 'Example/Greet')}'")

    install(text: capitals)

    assert_equal ["greet 1.1.0\n", 1], [says, versions.size]
  end

  def test_it_says_that_an_app_came_from_the_address_that_the_repository_had
    publish("1.0.0")
    install
    before = files
    moved = script.gsub("/example/greet/", "/other/greet/")
    had, has = [@server.releases, @server.releases.sub("example", "other")].map { |address| Regexp.escape(address) }
    line = "sh #{opt}/uninstall.sh"
    message = /\A#{opt} has an app that came from #{had}, and not from #{has}\.\nTo remove that one, run: #{line}\n/

    assert_match message, refusal(text: moved)
    assert_equal before, files
    renamed = release("2.0.0", several("hello")).gsub("/example/greet/", "/other/greet/").sub("name='hello'", "name='hi'")
    FileUtils.ln_s(File.readlink(command), command("hello"))
    assert_match message, refusal(text: renamed)

    FileUtils.rm(command("hello"))
    system(line, out: File::NULL)
    assert_empty files
  end

  def test_it_installs_the_newest_release_and_the_command_then_works
    publish("1.2.3")

    out, err, status = run_script(path: [File.join(@home, ".local/bin")])

    assert_equal 0, status, err
    assert_equal "greet 1.2.3 Ada\n", IO.popen([command, "Ada"], &:read)
    files = "#{@server.releases}/download/v1.2.3/greet-x86_64-linux.tar.gz"
    assert_equal "Looking for the newest release at #{@server.releases}/latest\nDownloading #{files}.sha256\nDownloading #{files}\n", err
    assert_includes out, "Putting the app in #{opt}\nPutting the command greet in #{@home}/.local/bin\nInstalled greet 1.2.3.\n"
    assert_empty Dir.children(File.join(@dir, "tmp"))
  end

  # A computer of its own kind: this one, by what its own uname says.
  def test_it_gets_the_build_of_the_computer_that_runs_it
    local = Fledge::Platform.local.name
    @tools = tools([*TOOLS, "curl", "wget", "uname", "getconf", "ldd", "sw_vers", "sysctl"])
    publish("1.2.3", platform: local)

    install(text: script(platforms: Fledge::Platform.names))

    assert_equal "greet 1.2.3\n", IO.popen([command], &:read)

    old = script(platforms: Fledge::Platform.names).gsub(/^(oldest_\w+)='.*'/, "\\1='99.0'")
    assert_match(/\Agreet needs (?:macOS|glibc|musl) 99\.0 or newer, and this computer has (?:macOS|glibc|musl) \d/, refusal(text: old))
  end

  # A shell that isn't the one its author tried is the usual one elsewhere.
  def test_it_runs_the_same_in_each_shell
    publish("1.2.3")
    outputs = %w[/bin/sh /bin/dash /bin/bash /bin/zsh].select { |shell| File.executable?(shell) }.map do |shell|
      out = install(shell:)
      FileUtils.rm_rf(File.join(@home, ".local"))
      out
    end

    assert_equal 1, outputs.uniq.size, outputs.uniq.join("\n---\n")
  end

  def test_the_last_line_takes_all_of_it_away
    publish("1.2.3")
    kept = File.join(@home, ".local/bin/other")
    FileUtils.mkdir_p(File.dirname(kept))
    File.write(kept, "")

    out = install

    assert_equal "sh #{opt}/uninstall.sh", line_after(/\ATo remove greet, run:\z/, out)
    assert_equal line_after(/\ATo remove greet, run:\z/, out), out.lines.last.strip
    assert_includes File.read(File.join(opt, "uninstall.sh")), "which install.sh installed from #{@server.releases}\n"
    assert_equal "Removed greet.\n", IO.popen(["sh", "-c", out.lines.last], &:read)
    assert_equal [".local/bin/other"], files
    refute_path_exists opt
  end

  # A person can add to a folder of their choosing, and put another program's
  # command where the app's was.
  def test_the_line_that_removes_it_deletes_nothing_that_the_script_did_not_put_there
    publish("1.0.0")
    folder = File.join(@dir, "place")
    FileUtils.mkdir_p(folder)
    out = install("--install-dir", folder)
    mine = ["notes", "bin/mine", "data-0123456789ab/notes", "1.0.0/greet-x86_64-linux/notes"]
    mine.each do |path|
      FileUtils.mkdir_p(File.dirname(File.join(folder, path)))
      File.write(File.join(folder, path), "mine")
    end
    FileUtils.ln_sf("/opt/other/greet", File.join(folder, "bin/greet"))

    system(line_after(/\ATo remove greet, run:\z/, out), out: File::NULL)

    left = Dir.glob("**/*", base: folder).reject { |path| File.directory?(File.join(folder, path)) }
    assert_equal [*mine, "bin/greet"].sort, left.sort
  end

  def test_only_the_commands_go_where_a_shell_looks
    app = self.app("program \"main.rb\" name=greet\nprogram \"bin/check\" name=\"greet-check\"\n", programs: ["bin/check"])
    publish("1.2.3", app:)

    install(text: script(app))

    assert_equal %w[greet greet-check], Dir.children(File.join(@home, ".local/bin")).sort
    assert_equal "greet-check 1.2.3\n", IO.popen([command("greet-check")], &:read)
  end

  # A program's file can have another name than the word a person types.
  def test_a_command_can_start_a_program_of_another_name
    app = self.app("packages { rubygems \"greet-cli\" }\n")
    @server.publish("1.2.3", archive("1.2.3", app:))

    install(text: script(app))

    assert_equal "#{app.name} 1.2.3\n", IO.popen([command("greet-cli")], &:read)
  end

  # The line that the script gives, run by the shell it is for, has that shell
  # find the command, now and when it starts again.
  def test_a_shell_that_does_not_find_the_command_gets_the_line_that_puts_it_right
    publish("1.2.3")
    { "sh" => ".profile", "bash" => ".bashrc", "zsh" => ".zshrc", "fish" => nil }.each do |shell, settings|
      found = ENV.fetch("PATH").split(":").map { |path| File.join(path, shell) }.find { |path| File.executable?(path) } or next

      out = install(shell: "/bin/sh", SHELL: found)
      line = line_after(/\AYour shell doesn't look for greet in .* yet\. To have it look there, now and in each new terminal, run:\z/, out)
      now, status = Open3.capture2e(environment, found, "-c", "#{line}; greet now", unsetenv_others: true)

      assert_equal ["greet 1.2.3 now\n", 0], [now, status.exitstatus], line
      again = settings ? ". ~/#{settings}; greet again" : "greet again"
      assert_equal "greet 1.2.3 again\n", Open3.capture2e(environment, found, "-c", again, unsetenv_others: true).first, line
      FileUtils.rm_rf(Dir.glob("{*,.[a-z]*}", base: @home).map { |path| File.join(@home, path) })
    end
  end

  def test_bash_on_a_mac_reads_its_settings_as_a_login_shell
    system_is("Darwin", "arm64", macos: "26.0", arm: 1)
    publish("1.2.3", platform: "arm64-darwin")

    assert_match(%r{>> #{@home}/\.bash_profile$}, install(SHELL: "/bin/bash"))
    File.write(File.join(@home, ".profile"), "")
    assert_match(%r{>> #{@home}/\.profile$}, install(SHELL: "/bin/bash"))
  end

  def test_a_shell_it_does_not_know_gets_the_folder_to_put_on_its_path
    publish("1.2.3")

    assert_includes install(SHELL: "/usr/bin/nu"), "Your shell doesn't look for greet in #{@home}/.local/bin yet. Put that folder first on its PATH.\n"
  end

  def test_running_it_again_upgrades_the_app
    app = self.app("name \"greet\"\nprogram \"main.rb\" name=greet\nprogram \"bin/check\" name=\"greet-check\"\n", programs: ["bin/check"])
    publish("1.2.3", app:)
    install(text: script(app))
    publish("1.3.0")

    install

    assert_equal "greet 1.3.0\n", IO.popen([command], &:read)
    assert_equal ["greet"], Dir.children(File.join(@home, ".local/bin")), "the command that 1.3.0 lacks is gone"
    assert_equal 1, Dir.glob("*/", base: opt).size
  end

  # An app of one command has its `name` for the command, so this is how one
  # renames it.
  def test_an_upgrade_that_renames_the_app_and_its_command_takes_the_old_one_away
    install(text: release("1.0.0", app("name \"greet\"\n")))

    install(text: release("2.0.0", app("name \"hello\"\n")))

    assert_equal ["hello"], Dir.children(bin)
    assert_equal ["hello"], Dir.children(File.join(@home, ".local/opt"))
  end

  # A command that a person deleted no longer says which version was there.
  def test_a_version_that_no_command_starts_is_gone_after_the_next_run
    publish("1.0.0")
    install
    FileUtils.rm(command)
    publish("2.0.0")
    install
    assert_equal 1, versions.size

    # What a run that was killed leaves.
    FileUtils.mkdir_p(File.join(opt, "0.9.0-0123456789ab/greet-x86_64-linux"))
    FileUtils.mkdir_p(File.join(opt, "0.8.0-0123456789ab-2"))
    File.write(File.join(opt, "0.8.0-0123456789ab-2/.installing"), "999999999\n")
    install

    assert_equal 1, versions.size
  end

  def test_running_it_again_on_the_newest_downloads_no_archive
    publish("1.2.3")
    install
    before = @server.requests.size

    out = install

    assert_includes out, "greet 1.2.3, the build for Linux with glibc on x86_64, is installed already, in #{opt}\n"
    assert_match(/^To remove greet, run:$/, out)
    assert_equal %w[latest tag/v1.2.3 download/v1.2.3/greet-x86_64-linux.tar.gz.sha256], @server.requests.drop(before).map { |path| path.delete_prefix("#{ReleaseServer::REPOSITORY}/") }
  end

  # A release's file can be replaced, and an installed one can be damaged.
  def test_running_it_again_replaces_a_build_that_is_not_the_releases_or_does_not_start
    publish("1.2.3")
    install
    publish("1.2.3", ruby: "exit 0 # again")
    install

    assert_includes File.read(Dir.glob(File.join(opt, "*/greet-x86_64-linux/bin/ruby")).fetch(0)), "again"

    assert_equal "greet 1.2.3\n", says
    assert_equal 1, versions.size
  end

  def test_running_it_again_repairs_an_app_that_lacks_a_program_or_a_folder
    publish("1.2.3")
    install

    ["*/greet-x86_64-linux/greet", "*/greet-x86_64-linux/app", "*/greet-x86_64-linux/bin", "*"].each do |lacking|
      FileUtils.rm_rf(Dir.glob(File.join(opt, lacking)).select { |path| File.basename(path).match?(/greet\z|app|bin|\d/) })
      install

      assert_equal "greet 1.2.3\n", says, lacking
      assert_path_exists File.join(File.dirname(File.readlink(command)), "app/main.rb"), lacking
      assert_path_exists File.join(File.dirname(File.readlink(command)), "bin/ruby"), lacking
      assert_equal 1, versions.size, lacking
    end
  end

  # Each way that a release can be wrong, with what the script says of it.
  def broken_releases
    name = "greet-x86_64-linux.tar.gz"
    whole = archive("2.0.0")
    {
      "cut short" => [
        /\AThe download failed.*To try again/m,
        lambda {
          publish("2.0.0")
          @server.file("v2.0.0", name, answer: [200, { "Content-Length" => File.size(whole).to_s }, File.binread(whole)[0, 200]])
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
        /isn't a checksum\.\nA proxy/,
        lambda {
          publish("2.0.0")
          @server.file("v2.0.0", "#{name}.sha256", "<html>")
        },
],
      "no build" => [/\AThe newest release of greet, v2\.0\.0, has no build for Linux with glibc on x86_64/, -> { @server.newest("v2.0.0") }],
      "a server's failure" => [
        /\AThe script couldn't download .*501/,
        lambda {
          publish("2.0.0")
          @server.file("v2.0.0", "#{name}.sha256", answer: [501, {}, ""])
        },
],
      "no program" => [/has no program named greet\./, -> { publish("2.0.0", programs: []) }],
      "a Ruby that doesn't start" => [/\Agreet 2\.0\.0 doesn't start on this computer: libm\.so: not found/, -> { publish("2.0.0", ruby: "echo 'libm.so: not found' >&2; exit 127") }],
      "a newer glibc" => [/\Agreet needs glibc 2\.40 or newer, and this computer has glibc 2\.39\./, -> { publish("2.0.0", config: { glibc: "2.40" }) }],
    }
  end

  def test_a_release_that_can_not_be_installed_leaves_nothing
    broken_releases.each do |what, (message, publish)|
      @server.withdraw("v2.0.0")
      publish.call

      assert_match(/#{message.source}.*\ngreet wasn't installed\.\n\z/m, refusal, what)
      assert_empty files, what
      refute_path_exists opt, what
    end
  end

  def test_a_failed_upgrade_leaves_the_version_that_was_there
    publish("1.2.3")
    install
    before = files
    said = File.read(File.join(opt, "uninstall.sh"))

    broken_releases.each do |what, (message, publish)|
      @server.withdraw("v2.0.0")
      publish.call

      assert_match(/#{message.source}.*\nThe greet that you had is still installed\.\n\z/m, refusal, what)
      assert_equal before, files, what
      assert_equal said, File.read(File.join(opt, "uninstall.sh")), what
      assert_equal "greet 1.2.3\n", IO.popen([command], &:read), what
    end
  end

  # An upgrade to other commands, which would have the app's folder under
  # another name.
  def test_a_failed_upgrade_to_other_commands_leaves_the_line_that_removes_what_is_there
    install(text: release("1.0.0", several("greet")))
    before = files
    records = File.read(File.join(opt, "uninstall.sh"))

    assert_match(/\nThe alibi that you had is still installed\.\n\z/, refusal(text: release("2.0.0", several("greet", "greet-check"), ruby: "exit 1")))

    assert_equal before, files
    assert_equal records, File.read(File.join(opt, "uninstall.sh"))
    refute_path_exists opt("alibi")
  end

  def test_it_says_that_the_app_is_installed_when_a_later_step_fails
    install(text: release("1.0.0", several("greet", "greet-check")))
    text = release("2.0.0", several("greet", "greet-check"))
    mv = File.readlink(File.join(@tools, "mv"))
    FileUtils.rm(File.join(@tools, "mv"))
    tool("mv", "case $* in */greet-check) echo 'mv: not permitted' >&2; exit 1 ;; esac\nexec #{mv} \"$@\"")

    out, err, status = run_script(text:)

    assert_equal 1, status, out
    assert_match(/^mv: not permitted\nThe script can't write in #{bin}\.\nalibi 2\.0\.0 is installed, in #{opt('alibi')}\n\z/, err)
    assert_equal "greet 2.0.0\n", says
  end

  # Each run waits for this file before the Ruby of the app it unpacked has
  # started, when its environment has GATE.
  GATED = '[ -z "${GATE-}" ] || { : >"$GATE.ready"; while [ ! -e "$GATE.go" ]; do sleep 0.1; done; }'

  def test_a_run_leaves_the_version_that_another_run_is_unpacking
    publish("1.2.3", ruby: GATED)
    gate = File.join(@dir, "gate")
    first = Thread.new { run_script(GATE: gate) }
    sleep 0.05 until File.exist?("#{gate}.ready") || !first.alive?

    install
    File.write("#{gate}.go", "")
    out, _, status = first.value

    assert_equal 0, status, out
    assert_equal ["greet 1.2.3\n", 1], [says, versions.size]
    assert_path_exists File.join(opt, "uninstall.sh")
  end

  def test_a_person_who_stops_it_keeps_what_was_there
    publish("1.2.3")
    install
    before = files
    publish("1.3.0")
    asked = Queue.new
    @server.file("v1.3.0", "greet-x86_64-linux.tar.gz", answer: [
      200,
      {},
      lambda { |client|
        client.write("x")
        asked << true
        sleep
      },
])
    input, output, waiting = Open3.popen2e(environment, "sh", unsetenv_others: true, pgroup: true)
    input.write(script)
    input.close
    asked.pop
    Process.kill(:INT, -waiting.pid)

    assert_equal 130, waiting.value.exitstatus || (waiting.value.termsig + 128), output.read
    assert_equal before, files
    assert_empty Dir.children(File.join(@dir, "tmp"))
  end

  def test_a_script_that_arrives_in_part_does_nothing
    publish("1.2.3")
    text = script
    ends = text.each_line.inject([0]) { |all, line| all << (all.last + line.bytesize) }
    # All but the last character that isn't blank.
    last = text.rstrip.bytesize - 1
    lengths = [*ends.each_slice(7).map(&:first), *((last - 60)..last)].select { |length| length <= last }

    lengths.each do |length|
      run_script(text: text.byteslice(0, length))

      assert_empty [@server.requests, files, Dir.children(File.join(@dir, "tmp"))].flatten, "of #{text.bytesize} bytes, the first #{length}"
    end
  end

  def test_a_person_can_ask_for_one_version
    publish("1.2.3")
    publish("1.3.0")

    [["--version", "1.2.3"], ["--version=1.2.3"], ["--version", "v1.2.3"]].each do |words|
      install(*words)
      assert_equal "greet 1.2.3\n", IO.popen([command], &:read), words
      install
      assert_equal "greet 1.3.0\n", IO.popen([command], &:read)
    end
    @server.publish("2.0.0", archive("2.0.0"))
    install("--version", "v2.0.0")
    assert_equal "greet 2.0.0\n", IO.popen([command], &:read)
    assert_match(/\Agreet has no release 9\.9 with a build for Linux with glibc on x86_64/, refusal("--version", "9.9"))
    assert_match(%r{\Av\.\./x can't be a version of greet\.}, refusal("--version", "../x"))
  end

  def test_a_person_can_ask_for_another_folder
    publish("1.2.3")
    ["#{@home}/it's my apps", "apps/../apps"].each do |folder|
      place = File.expand_path(folder, @dir)

      out = install("--install-dir", folder)

      assert_equal "greet 1.2.3\n", IO.popen([File.join(place, "bin/greet")], &:read)
      assert_equal ["greet"], Dir.children(File.join(place, "bin"))
      line = line_after(/\AYour shell doesn't look for greet/, out)
      assert_equal "greet 1.2.3\n", Open3.capture2e(environment, "sh", "-c", "#{line}; greet", unsetenv_others: true).first, line
      install("--install-dir", folder)
      system(line_after(/\ATo remove greet, run:\z/, out), out: File::NULL)
      refute_path_exists place
      refute_path_exists opt
    end
  end

  def test_it_leaves_what_it_did_not_put_there
    publish("1.2.3")
    FileUtils.mkdir_p(File.dirname(command))
    File.symlink("/opt/other/greet", command)

    assert_match(%r{\A#{command} is there already, and this script didn't put it there\. It leads to /opt/other/greet\.\nRemove it the way}, refusal)
    assert_empty @server.requests
    assert_equal "/opt/other/greet", File.readlink(command)

    File.write(File.join(@home, "notes"), "")
    assert_match(/\A#{@home} is there already, and this script didn't put it there\.\nGive the script another folder/, refusal("--install-dir", @home))

    place = File.join(@dir, "place")
    FileUtils.mkdir_p(place)
    install("--install-dir", place)
    other = script.gsub("/example/greet/", "/other/greet/")
    assert_match(%r{\A#{place} has an app that came from \S+/example/greet/releases, and not from}, refusal("--install-dir", place, text: other))
  end

  def test_it_says_when_another_installer_has_a_command_of_the_name
    publish("1.2.3")
    elsewhere = File.join(@dir, "elsewhere")
    FileUtils.mkdir_p(elsewhere)
    File.write(File.join(elsewhere, "greet"), "#!/bin/sh\necho other\n", perm: 0o755)
    bin = File.dirname(command)

    first = install(path: [elsewhere, bin])
    assert_includes first, "Another greet is at #{elsewhere}/greet, and your shell finds that one first. Remove the one you don't want.\n"
    line = line_after(/\AYour shell doesn't look for greet/, first)
    assert_equal "greet 1.2.3\n", Open3.capture2e(environment(path: [elsewhere, bin]), "sh", "-c", "#{line}; greet", unsetenv_others: true).first

    assert_includes install(path: [bin, elsewhere]), "Another greet is at #{elsewhere}/greet. Your shell finds this one first.\n"
    refute_match(/Another/, install(path: [bin]))
  end

  def test_a_computer_that_the_app_has_no_build_for_gets_nothing
    {
      ["Darwin", "x86_64"] => /\Agreet has no build for macOS on an Intel processor, which this computer has\.\nIt has builds for these platforms: arm64-darwin x86_64-linux aarch64-linux\ngreet wasn't installed\.\n\z/,
      ["Linux", "riscv64", { glibc: "2.39" }] => /\Agreet has no build for Linux with glibc on riscv64,/,
      ["Linux", "aarch64", { glibc: "2.39", bits: 32 }] => /\Agreet has no build for 32-bit Linux,/,
      ["FreeBSD", "amd64"] => /\Agreet has no build for FreeBSD on x86_64,/,
      ["MINGW64_NT-10.0", "x86_64"] => %r{\AThis script is for macOS and Linux\. On Windows, run this in PowerShell:\n  irm \S+/releases/latest/download/install\.ps1 \| iex\n},
      ["Linux", "x86_64", { glibc: "2.27" }] => /\Agreet needs glibc 2\.28 or newer, and this computer has glibc 2\.27\./,
      ["Linux", "aarch64", { glibc: "2.36" }] => /\Agreet needs glibc 2\.39 or newer, and this computer has glibc 2\.36\./,
    }.each do |(kernel, processor, more), message|
      system_is(kernel, processor, **more)
      assert_match(message, refusal, [kernel, processor, more])
    end
    system_is("Darwin", "arm64", macos: "15.7.1")
    assert_match(/\Agreet needs macOS 26\.0 or newer, and this computer has macOS 15\.7\.1\./, refusal)
    assert_empty [@server.requests, files].flatten
  end

  # Rosetta tells the shell that the processor is Intel's.
  def test_a_shell_that_rosetta_runs_gets_the_macs_own_build
    system_is("Darwin", "x86_64", macos: "26.1", arm: 1)
    publish("1.2.3", platform: "arm64-darwin")

    install

    assert_equal "greet 1.2.3\n", IO.popen([command], &:read)
    publish("1.3.0", platform: "arm64-darwin", config: { macos_minimum: "27.0" })
    assert_match(/\Agreet needs macOS 27\.0 or newer, and this computer has macOS 26\.1\./, refusal)
  end

  # A Linux with no getconf has an ldd that says its glibc's version.
  def test_ldd_tells_the_glibc_where_getconf_does_not
    system_is("Linux", "x86_64")
    tool("ldd", "echo 'ldd (Ubuntu GLIBC 2.27-3ubuntu1) 2.27'; echo 'Copyright (C) 2018'")

    assert_match(/\Agreet needs glibc 2\.28 or newer, and this computer has glibc 2\.27\./, refusal)
  end

  def test_it_says_which_program_it_needs_is_missing
    %w[curl wget tar sha256sum shasum].each { |name| FileUtils.rm_f(File.join(@tools, name)) }

    assert_match(/\AThis script runs programs that this computer doesn't have: curl or wget, sha256sum or shasum, tar\nInstall them/, refusal)
  end

  def test_it_downloads_with_wget_where_there_is_no_curl
    @tools = tools([*TOOLS, "wget"])
    skip "this computer has no wget" unless File.exist?(File.join(@tools, "wget"))
    system_is("Linux", "x86_64", glibc: "2.39")
    assert_match(%r{\AThe script found no release at \S+/latest}, refusal)
    publish("1.2.3")

    install

    assert_equal "greet 1.2.3\n", IO.popen([command], &:read)
    broken_releases.each do |what, (message, publish)|
      @server.withdraw("v2.0.0")
      publish.call
      assert_match(message, refusal, what)
    end
    assert_match(/\Agreet has no release 9\.9/, refusal("--version", "9.9"))
  end

  def test_wget_tells_a_missing_file_from_another_failure_in_any_language
    @tools = tools([*TOOLS, "wget"])
    real = File.join(@tools, "wget")
    skip "this computer has no wget" unless File.exist?(real)
    real = File.readlink(real)
    system_is("Linux", "x86_64", glibc: "2.39")
    # As GNU's wget says these in German, unless the locale is C.
    tool("wget", "[ \"${LC_ALL-}\" != C ] || exec #{real} \"$@\"\n" \
      "said=$(#{real} \"$@\" 2>&1); status=$?\n" \
      "printf '%s\\n' \"$said\" | sed 's/ERROR 404/FEHLER 404/; s/awaiting response\\.\\.\\./Antwort.../' >&2\nexit $status")
    publish("1.2.3")

    assert_match(/\Agreet has no release 9\.9/, refusal("--version", "9.9", LANG: "de_DE.UTF-8"))
    install("--version", "1.2.3", LANG: "de_DE.UTF-8")
  end

  # A server, or somebody between it and the person, can send a request for an
  # HTTPS address to an HTTP one, whose answer anybody on the way can change.
  # BusyBox's wget can't be told not to follow, so it takes nothing that came.
  def test_it_follows_no_redirect_from_https_to_http
    authority = TestAuthority.new
    certificate = File.join(@dir, "authority.pem")
    File.write(certificate, authority.pem)
    File.write(File.join(@dir, "wgetrc"), "ca_certificate = #{certificate}\n")
    trust = { CURL_CA_BUNDLE: certificate, SSL_CERT_FILE: certificate, WGETRC: File.join(@dir, "wgetrc") }
    plain = LoopbackServer.new
    @server.stop
    @server = ReleaseServer.new(tls: authority.server_context)
    publish("1.2.3")
    text = script
    clients = %w[curl wget].select { |name| ENV.fetch("PATH").split(":").any? { |path| File.executable?(File.join(path, name)) } }

    clients.each do |client|
      # BusyBox's wget runs ssl_client for HTTPS.
      @tools = tools([*TOOLS, client, "ssl_client"])
      system_is("Linux", "x86_64", glibc: "2.39")
      install(text:, **trust)
      FileUtils.rm_rf(File.join(@home, ".local"))

      @server.file("v1.2.3", "greet-x86_64-linux.tar.gz.sha256", answer: [302, { "Location" => plain.url("/sum") }, ""])
      said = refusal(text:, **trust)
      @server.newest("v1.2.3")
      publish("1.2.3")

      assert_match(/\AThe script couldn't download \S+\.sha256: .*\ngreet wasn't installed\.\n\z/m, said, client)
      follows = client == "wget" && !IO.popen(%w[wget --help], err: %i[child out], &:read).include?("--tries")
      assert_empty plain.requests, client unless follows
      plain.requests.clear
    end
  ensure
    plain&.stop
  end

  # ~/.local/bin can be on another file system than the app, and a file is
  # moved there in two steps, with none of its name between them.
  def test_a_command_is_replaced_in_one_step
    moves = File.join(@dir, "moves")
    mv = File.readlink(File.join(@tools, "mv"))
    FileUtils.rm(File.join(@tools, "mv"))
    tool("mv", "printf '%s\\n' \"$*\" >>'#{moves}'\nexec #{mv} \"$@\"")
    publish("1.2.3")

    install

    File.readlines(moves, chomp: true).each do |words|
      from, to = words.split.last(2)
      assert_equal File.dirname(to), File.dirname(from), words
    end
    assert_equal ["greet"], Dir.children(File.dirname(command))
  end

  def test_it_says_when_there_is_no_release_or_no_network
    assert_match(%r{\AThe script found no release at #{@server.releases}/latest\nIf this computer is online, greet may have no release yet\.\n}, refusal)
    text = script
    @server.stop
    assert_match(%r{\AThe script found no release at \S+/latest: \S.*\nIf}, refusal(text:))
    @server = ReleaseServer.new
  end

  def test_it_explains_itself_and_refuses_what_it_does_not_know
    assert_match(/\AInstalls greet, or upgrades it, from \S+\n\nUsage: install\.sh \[--version VERSION\] \[--install-dir FOLDER\]\n/, install("--help"))
    assert_operator install("--help").lines.reject { |line| line.include?("://") }.map { |line| line.chomp.size }.max, :<=, 80
    assert_match(/\AThis script has no option --verison\nThe options are/, refusal("--verison", "1.2.3", code: 2))
    assert_match(/\A--version needs a version after it/, refusal("--version", code: 2))
    assert_match(/\A--install-dir needs a folder after it/, refusal("--install-dir", "--version", code: 2))
    assert_empty @server.requests
  end
end
