# frozen_string_literal: true

require_relative "test_helper"
require "fileutils"
require "open3"
require "tmpdir"
require "yaml"

# installed.yml, which runs on every published tag, installs Fledge as
# the READMEs tell a developer to: their Gemfile line, with the release's
# tag, in hello's own Gemfile and in a Gemfile of Fledge's own, on every
# platform it builds for. v0.13.0 and v0.14.0 shipped when the README's
# way could build no desktop app, because the workflow wrote a line of
# its own; reading both files here keeps either from changing alone.
class WorkflowInstalledTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  # A stand-in for the script that says which command a phone takes, which
  # fails the way a missing ruby does.
  BROKEN_SCRIPT = "#!/usr/bin/env bash\necho 'phone-project-command.sh: ruby: command not found' >&2\nexit 127\n"

  # The jobs that install Fledge from the tag: desktops and phones.
  JOBS = %w[installed installed-mobile].freeze

  def test_the_readmes_give_one_gemfile_line
    assert_equal readme_md_line, readme_rdoc_line
  end

  def test_each_job_writes_the_readmes_line_into_hellos_gemfile_and_a_folder_of_fledges_own
    line = readme_md_line.sub(/tag: "v[^"]+"/, 'tag: "$TAG"')

    refute_equal readme_md_line, line, "the README's line names no tag"
    JOBS.each do |job|
      step = steps(job).find { |run| run.include?(line) }

      refute_nil step, "#{job} writes no Gemfile with the README's line, #{line}"
      assert_match(%r{for folder in "?\S*examples/hello"? "?\S*project"?; do}, step, "#{job} writes it in hello's folder and in one of Fledge's own")
      assert_equal 1, step.scan('gem "fledge"').size, "#{job} writes a second Gemfile line"
    end
  end

  def test_each_job_builds_hello_from_its_own_folder
    JOBS.each do |job|
      build = steps(job).find { |run| run.match?(%r{cd "?\S*examples/hello"?\n\s*bundle exec fledge (build |"\$\{project\[@\]\}")}) }

      refute_nil build, "#{job} does not run fledge build in hello's folder"
    end
  end

  # Fledge after 0.17.0 refuses `fledge build ios`, and a tag up to 0.17.0
  # takes nothing else, so the tag's version says which command the step
  # runs. Its error lines name the command that ran.
  def test_the_phone_step_runs_the_command_the_installed_fledge_takes
    {
      "v0.9.0" => "build ios",
      "v0.17.0" => "build ios",
      "v0.17.1" => "ios project",
      "v0.18.0" => "ios project",
      "v0.100.0" => "ios project",
    }.each do |tag, command|
      output, status = run_phone_step(tag, fail: false)

      assert_predicate status, :success?, output
      assert_equal ["exec fledge #{command}"] * 2, output.lines.grep(/\Aexec fledge /).map { |line| line.split(" -o ").first }, tag
    end
  end

  # installed-gem writes a phone's project from the gem built from the
  # tag, so a run by hand on a tag up to 0.17.0 meets the same refusal. The
  # step takes its command from the script that installed-mobile's step does.
  def test_installed_gems_phone_steps_run_the_command_the_installed_fledge_takes
    { "ios" => "Hello-ios/project.yml", "android" => "Hello-android/gradlew" }.each do |phone, kept|
      { "v0.17.0" => "build #{phone}", "v0.17.1" => "#{phone} project" }.each do |tag, command|
        output, status = run_gem_phone_step(phone, kept, tag)

        assert_predicate status, :success?, output
        assert_equal ["exec fledge #{command}"], output.lines.grep(/\Aexec fledge /).map { |line| line.split(" -o ").first }, "#{phone} #{tag}"
      end
    end
  end

  def test_the_script_names_the_command_a_phone_takes_from_the_tags_version
    {
      ["v0.9.0", "ios"] => "build ios",
      ["v0.17.0", "android"] => "build android",
      ["v0.17.1", "android"] => "android project",
      ["v0.100.0", "ios"] => "ios project",
    }.each do |(tag, phone), command|
      output, status = Open3.capture2e("bash", File.join(ROOT, ".github", "scripts", "phone-project-command.sh"), tag, phone)

      assert_predicate status, :success?, output
      assert_equal "#{command}\n", output, "#{phone} #{tag}"
    end
  end

  # A script that fails prints why, and no step goes on to run fledge with
  # no command after it.
  def test_each_phone_step_stops_with_the_message_of_a_script_that_fails
    output, status = run_phone_step("v0.18.0", fail: false, checks_script: BROKEN_SCRIPT)

    assert_failed_with_the_scripts_message(output, status, "installed-mobile's step")
    { "ios" => "Hello-ios/project.yml", "android" => "Hello-android/gradlew" }.each do |phone, kept|
      output, status = run_gem_phone_step(phone, kept, "v0.18.0", checks_script: BROKEN_SCRIPT)

      assert_failed_with_the_scripts_message(output, status, "installed-gem's #{phone} step")
    end
  end

  def test_the_phone_steps_error_lines_name_the_command_that_ran
    { "v0.17.0" => "fledge build ios", "v0.18.0" => "fledge ios project" }.each do |tag, command|
      output, status = run_phone_step(tag, fail: true)

      refute_predicate status, :success?
      assert_includes output, "::error::#{command} refused examples/hello", tag
    end
  end

  # Run by hand with a commit, the workflow installs that commit in place
  # of the tag, and it installs the tag when no commit is given.
  def test_a_dispatch_needs_no_commit
    triggers = workflow.fetch(true) # Psych reads YAML 1.1's on as true

    assert_includes triggers.dig("workflow_dispatch", "inputs").keys, "commit"
    refute triggers.dig("workflow_dispatch", "inputs", "commit", "required"), "a dispatch needs no commit"
  end

  # With inputs.commit empty, each form it takes is what the workflow was
  # without it: a checkout of the tag, an empty COMMIT, a job that runs.
  def test_a_commit_changes_nothing_when_none_is_given
    text = File.read(File.join(ROOT, ".github", "workflows", "installed.yml"))
    forms = text.scan(/\$\{\{([^}]*inputs\.commit[^}]*)\}\}/).flatten.map(&:strip).uniq

    refute_empty forms
    known = [
      "inputs.commit || needs.tag.outputs.tag",
      "inputs.commit",
      "!inputs.commit",
      "needs.tag.outputs.run == 'true' && !inputs.commit",
    ]
    assert_empty forms - known, "a form of inputs.commit the tag's run may not reduce to its old self"
    workflow.fetch("jobs").each do |name, job|
      (job["steps"] || []).each do |step|
        ref = step.dig("with", "ref")
        assert_includes [nil, "${{ inputs.commit || needs.tag.outputs.tag }}"], ref, "#{name} checks out #{ref}" if step["uses"].to_s.start_with?("actions/checkout@")
        commit = step.dig("env", "COMMIT")
        assert_includes [nil, "${{ inputs.commit }}"], commit, "#{name}'s COMMIT is #{commit}"
        step["run"].to_s.lines.grep(/COMMIT/).each do |line|
          assert_match(/\A\s*(\[ -z "\$COMMIT" \] \|\| |.*\$\{COMMIT:-\$TAG\}|.*-e COMMIT\b)/, line, "#{name} uses COMMIT unguarded")
        end
      end
    end
  end

  # README.md's Installation has a developer install the Bundler of the
  # release's runtimes and run it by its version. The jobs run those
  # commands with the version the release says, never one written here.
  def test_each_job_runs_the_commands_the_readme_gives_with_the_runtimes_bundler
    version, commands = readme_bundler_commands

    refute_empty commands
    JOBS.each do |job|
      lines = steps(job).find { |run| run.include?('gem "fledge"') }.lines.map { |line| line.strip.delete('"') }

      commands.each do |command|
        spellings = ["${bundler}", "$bundler"].map { |variable| command.gsub(version, variable) }

        assert_predicate spellings & lines, :any?, "#{job} does not run #{command}"
      end
    end
    refute_includes File.read(File.join(ROOT, ".github", "workflows", "installed.yml")), version, "installed.yml names Bundler #{version}, which the release says"
  end

  def test_each_job_asks_for_the_bundler_of_the_runtime_it_builds_with
    {
      "installed" => "${{ matrix.platform }}",
      "installed-mobile" => "${{ matrix.phone }}",
    }.each do |job, platform|
      step = workflow.dig("jobs", job, "steps").find { |candidate| candidate["run"].to_s.include?('gem "fledge"') }

      assert_equal platform, step.dig("env", "PLATFORM"), job
      assert_equal "${{ github.token }}", step.dig("env", "GH_TOKEN"), job
    end
  end

  # The step's script, as YAML parsed it, with stand-ins that log what
  # they were asked to run, and a script that says the runtime holds 9.9.9.
  def test_the_steps_install_fledge_with_the_bundler_the_script_names
    { "installed" => "x86_64-linux", "installed-mobile" => "ios" }.each do |job, platform|
      output, status, log = run_install_step(job, platform)

      assert_predicate status, :success?, output
      assert_equal [
        "runtime-bundler.sh v0.19.1 #{platform}",
        "gem install bundler -v 9.9.9",
        *["bundle _9.9.9_ install", "bundle exec fledge --version"] * 2,
      ], log.lines(chomp: true), job
    end
  end

  def test_a_step_stops_when_the_script_names_no_bundler
    output, status, log = run_install_step("installed", "x86_64-linux", bundler_script: "#!/bin/sh\necho 'no Bundler' >&2\nexit 1\n")

    refute_predicate status, :success?, output
    refute_includes log, "gem install", "the step went on with no version"
  end

  # The Bundler is the version in the name of the default gem's
  # specification in the runtime's archive, wherever the archive keeps its
  # gems, and nothing a notices file says.
  def test_the_script_prints_the_bundler_the_runtimes_archive_holds
    {
      "x86_64-linux" => "fledge-runtime-x86_64-linux/lib/ruby/gems/4.1.0+8/specifications/default",
      "x64-mingw-ucrt" => "fledge-runtime-x64-mingw-ucrt/ruby/lib/ruby/gems/4.1.0+8/specifications/default",
    }.each do |platform, folder|
      output, status, log = run_runtime_bundler("v0.19.1", platform, ["#{folder}/bundler-4.1.1.gemspec", "#{folder}/csv-3.3.5.gemspec", "#{folder}/../../gems/bundler-9.9.9/lib/bundler.rb"])

      assert_predicate status, :success?, output
      assert_equal "4.1.1\n", output, platform
      assert_equal "release download v0.19.1 --repo setdef/Fledge --pattern fledge-runtime-0.19.1-#{platform}.tar.gz --output -\n", log
    end
  end

  # An iOS runtime holds a Ruby for each slice of its framework.
  def test_the_script_prints_one_version_when_the_archive_holds_the_same_bundler_twice
    folders = %w[ios-arm64 ios-arm64_x86_64-simulator].map { |slice| "fledge-runtime-ios/Ruby.xcframework/#{slice}/lib/ruby/gems/4.1.0+8/specifications/default" }
    output, status, = run_runtime_bundler("v0.19.1", "ios", folders.map { |folder| "#{folder}/bundler-4.1.1.gemspec" })

    assert_predicate status, :success?, output
    assert_equal "4.1.1\n", output
  end

  def test_the_script_fails_when_the_archive_holds_no_default_bundler
    output, status, = run_runtime_bundler("v0.19.1", "ios", ["fledge-runtime-ios/lib/ruby/gems/4.1.0+8/specifications/default/csv-3.3.5.gemspec", "fledge-runtime-ios/lib/ruby/gems/4.1.0+8/specifications/bundler-4.0.0.gemspec"])

    refute_predicate status, :success?, output
    assert_includes output, "fledge-runtime-0.19.1-ios.tar.gz of v0.19.1 holds no specification of a default Bundler"
  end

  def test_the_script_fails_when_the_archive_holds_default_bundlers_of_two_versions
    folder = "fledge-runtime-ios/lib/ruby/gems/4.1.0+8/specifications/default"
    output, status, = run_runtime_bundler("v0.19.1", "ios", ["#{folder}/bundler-4.1.1.gemspec", "#{folder}/bundler-4.1.2.gemspec"])

    refute_predicate status, :success?, output
    assert_includes output, "holds default Bundlers of more than one version: 4.1.1 4.1.2"
  end

  def test_given_a_commit_each_job_installs_it_in_place_of_the_tag
    JOBS.each do |job|
      step = steps(job).find { |run| run.include?('gem "fledge"') }

      assert_includes step, %(GEMFILE\n  [ -z "$COMMIT" ] || { sed "s|tag: \\"$TAG\\"|ref: \\"$COMMIT\\"|" "$folder/Gemfile" > "$folder/Gemfile.commit" && ) +
        %(mv "$folder/Gemfile.commit" "$folder/Gemfile"; }\n), "#{job} installs no commit"
    end
    assert_equal "${{ needs.tag.outputs.run == 'true' && !inputs.commit }}", workflow.dig("jobs", "package-managers", "if"), "the recipes' job, which installs the tag, runs with a commit"
  end

  # Served from a mirror, the runtime's download names the mirror, and
  # the step looks for it there.
  def test_the_phone_step_finds_the_download_from_a_mirror
    output, status = run_phone_step("v0.18.0", fail: false, mirror: "http://127.0.0.1:8766")

    assert_predicate status, :success?, output
    assert_includes output, "http://127.0.0.1:8766/v0.18.0"
  end

  # The built gem depends on gems that only a repository holds, such as
  # kdl, so gem install --local refuses the file alone. Installed from its
  # path, fledge comes from the file and its dependencies from RubyGems.org.
  def test_the_gem_job_installs_the_built_file_with_its_dependencies
    step = steps("installed-gem").find { |run| run.match?(/gem install .*fledge\.gem/) }

    refute_nil step, "installed-gem installs no built gem"
    refute_match(/gem install --local/, step, "installed-gem installs the built gem without its dependencies")
  end

  # The phone step's script, as YAML parsed it, run by bash with a stand-in
  # for bundle that prints its arguments and says what the step greps for.
  private def run_phone_step(tag, fail:, checks_script: nil, mirror: nil)
    script = steps("installed-mobile").find { |run| run.include?("Downloading fledge-runtime-") }
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p([File.join(dir, "bin"), File.join(dir, "work", "examples", "hello"), File.join(dir, "work", "test", "fixtures", "mobile_app"), File.join(dir, "temp", "dist"), File.join(dir, "temp", "project"), File.join(dir, "temp", "cache", "fledge", "runtimes")])
      put_checks_in(File.join(dir, "work"), checks_script)
      stub = File.join(dir, "bin", "bundle")
      File.write(stub, <<~SH)
        #!/bin/sh
        echo "$@"
        echo "Downloading fledge-runtime-x-ios.tar.gz" >&2
        echo "Downloading fledge-runtime-x-ios.tar.gz from ${FLEDGE_RUNTIME_MIRROR:-https://github.com/setdef/Fledge/releases/download}/$TAG" >&2
        #{'exit 1' if fail}
      SH
      File.chmod(0o755, stub)
      env = {
        "TAG" => tag,
        "PHONE" => "ios",
        "FLEDGE_RUNTIME_MIRROR" => mirror,
        "GITHUB_WORKSPACE" => File.join(dir, "work"),
        "RUNNER_TEMP" => File.join(dir, "temp"),
        "PATH" => [File.join(dir, "bin"), ENV.fetch("PATH")].join(File::PATH_SEPARATOR),
      }
      Open3.capture2e(env, "bash", "-e", "-c", script)
    end
  end

  # installed-gem's step that writes one phone's project, as YAML parsed it,
  # with a stand-in for bundle that prints its arguments, and the files the
  # step then looks for already where fledge would have put them.
  private def run_gem_phone_step(phone, kept, tag, checks_script: nil)
    script = steps("installed-gem").find { |run| run.include?("phones/#{kept}") }
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p([File.join(dir, "bin"), File.join(dir, "work", "examples", "hello"), File.join(dir, "temp", "project")])
      put_checks_in(File.join(dir, "work"), checks_script)
      [kept, (phone == "ios") ? "Hello-ios/Host/main.m" : "Hello-android/gradle/wrapper/gradle-wrapper.jar"].each do |path|
        FileUtils.mkdir_p(File.dirname(File.join(dir, "temp", "phones", path)))
        FileUtils.touch(File.join(dir, "temp", "phones", path))
      end
      # On Windows, bash takes a file for executable by its first line, not by its mode.
      File.write(File.join(dir, "temp", "phones", kept), "#!/bin/sh\n")
      FileUtils.chmod(0o755, File.join(dir, "temp", "phones", kept))
      File.write(File.join(dir, "bin", "bundle"), "#!/bin/sh\necho \"$@\"\n")
      File.chmod(0o755, File.join(dir, "bin", "bundle"))
      env = {
        "TAG" => tag,
        "GITHUB_WORKSPACE" => File.join(dir, "work"),
        "RUNNER_TEMP" => File.join(dir, "temp"),
        "PATH" => [File.join(dir, "bin"), ENV.fetch("PATH")].join(File::PATH_SEPARATOR),
      }
      Open3.capture2e(env, "bash", "-e", "-c", script)
    end
  end

  # The step that installs Fledge in +job+, as YAML parsed it, run in a
  # workspace where the script that names the Bundler is a stand-in
  # (+bundler_script+, or one that prints 9.9.9), where gem and bundle only
  # log their arguments, and bundle exec fledge --version prints the tag's.
  # Returns the output, the status, and the log.
  private def run_install_step(job, platform, bundler_script: nil)
    script = steps(job).find { |run| run.include?('gem "fledge"') }
    Dir.mktmpdir do |dir|
      work = File.join(dir, "work")
      FileUtils.mkdir_p([File.join(dir, "bin"), File.join(work, "examples", "hello"), File.join(dir, "temp")])
      log = File.join(dir, "log")
      FileUtils.touch(log)
      [".github", "checks/.github"].each do |root|
        path = File.join(work, root, "scripts", "runtime-bundler.sh")
        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, bundler_script || "#!/bin/sh\necho \"runtime-bundler.sh $*\" >> \"$LOG\"\necho 9.9.9\n")
        File.chmod(0o755, path)
      end
      {
        "gem" => "#!/bin/sh\necho \"gem $*\" >> \"$LOG\"\n",
        "bundle" => "#!/bin/sh\necho \"bundle $*\" >> \"$LOG\"\n[ \"$1 $2\" != \"exec fledge\" ] || echo \"fledge ${TAG#v}\"\n",
      }.each do |name, body|
        File.write(File.join(dir, "bin", name), body)
        File.chmod(0o755, File.join(dir, "bin", name))
      end
      env = {
        "TAG" => "v0.19.1",
        "COMMIT" => "",
        "PLATFORM" => platform,
        "LOG" => log,
        "GITHUB_WORKSPACE" => work,
        "RUNNER_TEMP" => File.join(dir, "temp"),
        "PATH" => [File.join(dir, "bin"), ENV.fetch("PATH")].join(File::PATH_SEPARATOR),
      }
      output, status = Open3.capture2e(env, "bash", "-e", "-c", script, chdir: work)
      [output, status, File.read(log)]
    end
  end

  # The script that names the Bundler, run with a stand-in for gh that logs
  # its arguments and prints +notices+.
  # The script's answer for a release whose runtime archive, which a gh
  # that serves it stands in for, holds an empty file at each of +paths+.
  private def run_runtime_bundler(tag, platform, paths)
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "bin"))
      paths.each do |path|
        FileUtils.mkdir_p(File.dirname(File.join(dir, "archive", path)))
        File.binwrite(File.join(dir, "archive", path), "")
      end
      _, status = Open3.capture2e("tar", "-czf", "archive.tar.gz", "-C", "archive", ".", chdir: dir)
      raise "tar failed" unless status.success?

      File.binwrite(File.join(dir, "bin", "gh"), "#!/bin/sh\necho \"$*\" >> \"$LOG\"\ncat \"$ARCHIVE\"\n")
      File.chmod(0o755, File.join(dir, "bin", "gh"))
      env = {
        "GITHUB_REPOSITORY" => "setdef/Fledge",
        "LOG" => File.join(dir, "log"),
        "ARCHIVE" => File.join(dir, "archive.tar.gz"),
        "PATH" => [File.join(dir, "bin"), ENV.fetch("PATH")].join(File::PATH_SEPARATOR),
      }
      output, status = Open3.capture2e(env, "bash", File.join(ROOT, ".github", "scripts", "runtime-bundler.sh"), tag, platform)
      [output, status, File.exist?(env["LOG"]) ? File.binread(env["LOG"]) : ""]
    end
  end

  # What installed.yml's second checkout, of the checks, puts in a
  # workspace: the scripts as trunk has them, whatever the tag has.
  # With +script+, the phone command's script is that text instead.
  private def put_checks_in(workspace, script)
    scripts = File.join(workspace, "checks", ".github")
    FileUtils.mkdir_p(scripts)
    FileUtils.cp_r(File.join(ROOT, ".github", "scripts"), scripts)
    return unless script

    path = File.join(scripts, "scripts", "phone-project-command.sh")
    File.write(path, script)
    File.chmod(0o755, path)
  end

  private def assert_failed_with_the_scripts_message(output, status, step)
    refute_predicate status, :success?, "#{step} went on: #{output}"
    assert_includes output, "ruby: command not found", step
    refute_includes output, "-o ", "#{step} ran fledge with no command"
  end

  private def workflow
    YAML.safe_load_file(File.join(ROOT, ".github", "workflows", "installed.yml"))
  end

  private def readme_md_line
    section = File.read(File.join(ROOT, "README.md"))[/^## Installation\n.*?(?=^## )/m]
    lines = section.scan(/^gem "fledge".*$/)

    assert_equal 1, lines.size, "README.md's Installation shows one Gemfile line"
    lines.first
  end

  # The Bundler version README.md's Installation names, and the commands
  # its console block has a developer run to install it, which name it.
  private def readme_bundler_commands
    section = File.read(File.join(ROOT, "README.md"))[/^## Installation\n.*?(?=^## )/m]
    version = section[/with Bundler (\d[\d.]*\d),/, 1]
    commands = section[/^```console\n.*?^```$/m].scan(/^\$ (.*)$/).flatten.grep(/bundler|bundle _/)

    refute_nil version, "README.md's Installation names no Bundler version"
    [version, commands]
  end

  private def readme_rdoc_line
    lines = File.read(File.join(ROOT, "README.rdoc")).scan(/^ +(gem "fledge".*)$/).flatten.uniq

    assert_equal 1, lines.size, "README.rdoc shows one Gemfile line"
    lines.first
  end

  private def steps(job)
    workflow = YAML.safe_load_file(File.join(ROOT, ".github", "workflows", "installed.yml"))
    workflow.dig("jobs", job, "steps").filter_map { |step| step["run"] }
  end
end
