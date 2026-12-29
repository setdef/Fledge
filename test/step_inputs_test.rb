# frozen_string_literal: true

require_relative "test_helper"
require "open3"
require "tmpdir"
require "yaml"
require_relative "../tasks/step_inputs"

# The files each of ci.yml's checks reads, and their digest at a commit
# (tasks/step_inputs.rb), in a repository of the test's own.
class StepInputsTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir
    sh("git", "init", "-q")
    write("runtime/sources.yml", "pins\n")
    write("runtime/audited.yml", "found\n")
    write("lib/fledge/version.rb", "VERSION = 1\n")
    write("docs/guide.md", "words\n")
    sh("git", "add", "-A")
  end

  def teardown = FileUtils.rm_rf(@dir)

  def test_a_check_is_of_the_kind_its_name_starts_with
    assert_equal "runtime", StepInputs.kind("runtime-x86_64-linux")
    assert_equal "android-project", StepInputs.kind("android-project-arm64-darwin")
    assert_equal "audit", StepInputs.kind("audit-linux-x64")
    assert_equal "deb-install", StepInputs.kind("deb-install-aarch64-linux")
    assert_equal "system-library-install", StepInputs.kind("system-library-install-x86_64-linux")
    assert_equal "msix-install", StepInputs.kind("msix-install-x64-mingw-ucrt")
    assert_equal "seal", StepInputs.kind("seal")
    assert_equal "setup-program", StepInputs.kind("setup-program")
    assert_equal "cross-gems", StepInputs.kind("cross-gems-x64-mingw-ucrt")
    assert_raises(ArgumentError) { StepInputs.kind("lint") }
  end

  # A repair of one test costs the next run that tier alone.
  def test_a_changed_test_is_an_input_of_its_own_tier_alone
    before = %w[unit-arm64-darwin integration-arm64-darwin ios-tests].to_h { |check| [check, inputs.digest(check)] }
    changed = lambda do |path|
      write(path, "changed\n")
      sh("git", "add", "-A")
      now = before.keys.to_h { |check| [check, inputs.digest(check)] }
      before.reject { |check, digest| digest == now.fetch(check) }.keys.tap { before = now }
    end

    assert_equal %w[unit-arm64-darwin], changed.call("test/cli_test.rb")
    assert_equal %w[integration-arm64-darwin ios-tests], changed.call("test/integration/exe_test.rb")
    assert_equal before.keys, changed.call("test/support/gems.rb")
    assert_equal before.keys, changed.call("lib/fledge/cli.rb")
  end

  def test_a_runtimes_files_are_its_builds_inputs_less_what_ci_writes
    listed = inputs.listing("runtime-x86_64-linux").map { |line| line.split(" ", 2).last }.sort

    assert_equal %w[runtime/sources.yml], listed
  end

  def test_the_digest_changes_with_a_file_the_check_reads_and_not_with_another
    before = inputs.digest("runtime-x86_64-linux")
    write("docs/guide.md", "other words\n")
    write("runtime/audited.yml", "found again\n")
    sh("git", "add", "-A")

    assert_equal before, inputs.digest("runtime-x86_64-linux")
    write("runtime/sources.yml", "moved\n")
    sh("git", "add", "-A")

    refute_equal before, inputs.digest("runtime-x86_64-linux")
  end

  # What a build reads compiled files with decides bytes of a runtime, and
  # the rest of Gemfile.lock doesn't. A check that runs fledge build runs it
  # with the whole bundle, so it reads the whole file.
  def test_a_runtimes_digest_reads_the_lockfiles_lines_of_the_reader_gems_alone
    lock = -> (elftools, rake) { "CHECKSUMS\n  bindata (3.0.1) sha256=#{'b' * 64}\n  elftools (#{elftools}) sha256=#{'e' * 64}\n  ruby-macho (7.0.0) sha256=#{'c' * 64}\n  rake (#{rake}) sha256=#{'a' * 64}\n" }
    write("Gemfile.lock", lock.call("2.2.0", "13.0.0"))
    sh("git", "add", "-A")
    before = inputs.digest("runtime-x86_64-linux")
    write("Gemfile.lock", lock.call("2.2.0", "13.4.2"))
    sh("git", "add", "-A")

    assert_equal before, inputs.digest("runtime-x86_64-linux")
    write("Gemfile.lock", lock.call("2.3.0", "13.4.2"))
    sh("git", "add", "-A")

    refute_equal before, inputs.digest("runtime-x86_64-linux")
  end

  def test_each_platform_has_a_digest_of_its_own
    refute_equal inputs.digest("runtime-x86_64-linux"), inputs.digest("runtime-aarch64-linux")
    assert_match(/\A\h{24}\z/, inputs.digest("integration-x86_64-linux"))
  end

  # A change to the commands of a check's own steps in ci.yml runs that
  # check again, and a change to another step's does not.
  def test_the_digest_reads_the_check_s_own_steps_of_ci_yml
    write(StepInputs::WORKFLOW, workflow("bundle exec rake test", "make audit"))
    sh("git", "add", "-A")
    before = inputs.digest("integration-x86_64-linux")
    write(StepInputs::WORKFLOW, workflow("bundle exec rake test", "make audit again"))
    sh("git", "add", "-A")

    assert_equal before, inputs.digest("integration-x86_64-linux")
    write(StepInputs::WORKFLOW, workflow("bundle exec rake test TESTOPTS=-v", "make audit again"))
    sh("git", "add", "-A")

    refute_equal before, inputs.digest("integration-x86_64-linux")
  end

  # A run checks the commit that Cutter makes for a release, on the newest
  # push, with the steps of the push that started it. Were a pass recorded
  # for the newer steps, no run would do them.
  def test_the_digest_reads_the_steps_of_the_commit_whose_workflow_runs
    write(StepInputs::WORKFLOW, workflow("bundle exec rake test", "make audit"))
    sh("git", "add", "-A")
    sh("git", "-c", "user.name=T", "-c", "user.email=t@example.com", "commit", "-q", "-m", "the push that started the run")
    ran = inputs.digest("integration-x86_64-linux")
    write(StepInputs::WORKFLOW, workflow("bundle exec rake test TESTOPTS=-v", "make audit"))
    sh("git", "add", "-A")

    refute_equal ran, inputs.digest("integration-x86_64-linux")
    assert_equal ran, StepInputs.new(root: @dir, workflow_of: "HEAD").digest("integration-x86_64-linux")
  end

  # git's pathspecs know no braces, and several of the lists' globs hold them.
  def test_a_glob_with_braces_reads_each_file_it_names
    files = %w[lib/fledge/rcodesign.rb lib/fledge/nsis/host.rb]
    files.each { |path| write(path, "one\n") }
    sh("git", "add", "-A")
    listed = -> (check) { inputs.listing(check).map { |line| line.split(" ", 2).last } & files }

    assert_equal %w[lib/fledge/nsis/host.rb lib/fledge/rcodesign.rb], listed.call("seal").sort
    assert_equal %w[lib/fledge/nsis/host.rb], listed.call("setup-program")
  end

  # A check that runs fledge build reads all of Fledge that the build may
  # load, and the runtime that the app is built on.
  def test_a_check_that_builds_an_app_reads_all_of_fledge_and_the_runtime
    checks = %w[
      deb-install-x86_64-linux
      system-library-install-x86_64-linux
      msix-install-x64-mingw-ucrt
      android-project-arm64-darwin
      cross-gems-x64-mingw-ucrt
      audit-linux-x64
    ]

    %w[lib/fledge/assembly.rb runtime/sources.yml Gemfile.lock mise.toml].each do |path|
      write(path, "one\n")
      sh("git", "add", "-A")
      before = checks.map { |check| inputs.listing(check) }
      write(path, "two\n")
      sh("git", "add", "-A")

      checks.zip(before).each { |check, listed| refute_equal listed, inputs.listing(check), "#{check} #{path}" }
    end
  end

  # The tools a runtime is built with, and those rcodesign's seal and
  # makensis' setup programs are written with, decide what they make.
  def test_the_pins_of_the_tools_are_inputs_of_what_they_make
    %w[runtime-x64-mingw-ucrt seal setup-program site].each do |check|
      write("mise.toml", "one\n")
      sh("git", "add", "-A")
      before = inputs.digest(check)
      write("mise.toml", "two\n")
      sh("git", "add", "-A")

      refute_equal before, inputs.digest(check), check
    end
  end

  # A composite action hands a step its files, so a change to one can change
  # what a check finds.
  def test_every_check_reads_the_composite_actions
    checks = StepInputs::KINDS.keys.to_h { |kind| [kind, inputs.digest(kind)] }
    write(".github/actions/from-leg/action.yml", "runs: {}\n")
    sh("git", "add", "-A")

    checks.each { |check, before| refute_equal before, inputs.digest(check), check }
  end

  # The setup of a leg, its matrix, and the environment come before each
  # check, though no step of them is the check's.
  def test_the_digest_reads_the_setup_that_every_check_of_the_legs_follows
    write(StepInputs::WORKFLOW, workflow("bundle exec rake test", "make audit"))
    sh("git", "add", "-A")
    before = inputs.digest("integration-x86_64-linux")
    [
      { "env" => { "BUNDLE_FROZEN" => "false" } },
      { "defaults" => { "run" => { "shell" => "sh" } } },
      { "job" => { "env" => { "PLATFORM" => "other" } } },
      { "step" => { "name" => "Install the bundle", "run" => "bundle install" } },
    ].each do |change|
      write(StepInputs::WORKFLOW, workflow("bundle exec rake test", "make audit", **change.transform_keys(&:to_sym)))
      sh("git", "add", "-A")

      refute_equal before, inputs.digest("integration-x86_64-linux"), change.keys.first
    end
  end

  # Each leg lists the apps a change to them builds, which no check's pass
  # says anything about.
  def test_the_digest_does_not_read_the_apps_a_leg_may_build
    write(StepInputs::WORKFLOW, workflow("bundle exec rake test", "make audit", job: { "strategy" => { "matrix" => { "include" => [{ "leg" => "macos", "apps" => "one" }] } } }))
    sh("git", "add", "-A")
    before = inputs.digest("integration-x86_64-linux")
    write(StepInputs::WORKFLOW, workflow("bundle exec rake test", "make audit", job: { "strategy" => { "matrix" => { "include" => [{ "leg" => "macos", "apps" => "two" }] } } }))
    sh("git", "add", "-A")

    assert_equal before, inputs.digest("integration-x86_64-linux")
  end

  private def workflow(tests, audit, env: {}, defaults: {}, job: {}, step: nil)
    steps = [
      { "name" => "Run the tests", "if" => "steps.plan.outputs[format('integration-{0}', matrix.platform)] == 'true'", "run" => tests },
      { "name" => "Audit", "if" => "steps.plan.outputs.audit-linux-x64 == 'true'", "run" => audit },
    ]
    YAML.dump({ "env" => env, "defaults" => defaults, "jobs" => { "check" => job.merge("steps" => [step, *steps].compact) } })
  end

  private def inputs = StepInputs.new(root: @dir)

  private def write(path, text)
    FileUtils.mkdir_p(File.dirname(File.join(@dir, path)))
    File.write(File.join(@dir, path), text)
  end

  private def sh(*command)
    out, status = Open3.capture2e(*command, chdir: @dir)
    raise out unless status.success?
  end
end
