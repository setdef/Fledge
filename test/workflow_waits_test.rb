# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/ci_plan"
require "open3"
require "yaml"

# The jobs that ci.yml's legs wait for are named in the steps that wait,
# and a job renamed in the matrix would be waited for no longer. The wait
# fails at once for a job the run lacks (PassedSteps#wait), but only in a
# run, so this holds each name to the matrix.
class WorkflowWaitsTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  CI = YAML.load_file(File.join(ROOT, ".github/workflows/ci.yml"), aliases: true)
  CHECK = CI.fetch("jobs").fetch("check")
  LEGS = CHECK.dig("strategy", "matrix", "include")
  FROM_LEG = YAML.load_file(File.join(ROOT, ".github/actions/from-leg/action.yml"))

  # The job that uploads +runtime+: that of the leg, other than the
  # x86_64 Linux one, which audits them all, whose plan has it.
  def uploader(runtime)
    leg = CIPlan::LEGS.find { |name, checks| name != "linux-x64" && checks.include?("runtime-#{runtime}") }.first
    "Check (#{LEGS.find { |each| each.fetch('leg') == leg }.fetch('name')})"
  end

  def test_the_audit_waits_for_the_job_of_each_runtime_it_audits_that_another_leg_builds
    step = CHECK.fetch("steps").find { |each| each["name"].to_s.start_with?("Wait for the other legs' runtimes") }
    asks = CIPlan::AUDITED.fetch("audit-linux-x64").flat_map { |platform| waits(step.fetch("run"), platform) }

    expected = %w[x64-mingw-ucrt aarch64-mingw-ucrt arm64-darwin ios aarch64-linux aarch64-linux-musl].map do |platform|
      ["runtime-#{platform}", uploader(platform)]
    end
    assert_equal expected, asks
  end

  # Every system that runs rcodesign seals an app, and the macOS leg waits
  # for each leg's and verifies one of each system, by name, so that none
  # goes unjudged.
  def test_the_macos_leg_verifies_an_app_from_each_system_that_runs_rcodesign
    others = LEGS.select { |leg| CIPlan::SEAL_LEGS.include?(leg.fetch("leg")) && leg.fetch("system") != "macOS" }
    wait = CHECK.fetch("steps").find { |each| each["name"].to_s.start_with?("Wait for the apps the other legs sealed") }
    verify = CHECK.fetch("steps").find { |each| each["name"].to_s.start_with?("Verify and open each system's sealed app") }

    assert_equal(others.map { |leg| ["sealed-#{leg.fetch('platform')}", leg_job(leg.fetch("platform"))] }, waits(wait.fetch("run"), ""))
    platforms = others.flat_map { |leg| leg.values_at("platform", "musl") }.compact
    assert_equal platforms.sort, verified(verify.fetch("run")).sort
  end

  # The x64 Windows leg waits for the setup programs of each other leg that
  # writes them, and compares those of each system by name.
  def test_the_x64_windows_leg_compares_the_setup_programs_of_each_other_system
    others = LEGS.select { |leg| CIPlan::SETUP_LEGS.include?(leg.fetch("leg")) && leg.fetch("leg") != "windows-x64" }
    wait = CHECK.fetch("steps").find { |each| each["name"].to_s.start_with?("Wait for the setup programs the other legs wrote") }
    compare = CHECK.fetch("steps").find { |each| each["name"].to_s.start_with?("Compare each system's setup programs") }

    assert_equal(others.map { |leg| ["setup-programs-#{leg.fetch('platform')}", leg_job(leg.fetch("platform"))] }.sort, waits(wait.fetch("run"), "").sort)
    platforms = others.flat_map { |leg| leg.values_at("platform", "musl") }.compact
    assert_equal ["x64-mingw-ucrt", *platforms.sort], verified(compare.fetch("run")).then { |first, *rest| [first, *rest.sort] }
  end

  # The leg that compiles gems for another system takes each such system's
  # runtime from that system's leg, and that leg takes the apps from the
  # compiling leg and loads the one for its platform.
  def test_each_platform_compiled_for_waits_for_the_compiling_leg_and_it_for_that_platforms_runtime
    taken = CHECK.fetch("steps").select { |step| step["uses"] == "./.github/actions/from-leg" }.map { |step| step.fetch("with") }

    CIPlan::CROSS_COMPILERS.each do |compiler, platforms|
      compiled = LEGS.find { |leg| leg.fetch("leg") == compiler }.fetch("platform")
      platforms.each do |platform|
        runtime = taken.find { |each| each.fetch("name") == "runtime-#{platform}" }
        assert_equal leg_job(platform.delete_suffix("-musl")), runtime&.fetch("job"), platform
      end
      apps = taken.find { |each| each.fetch("name") == "cross-gems-#{compiled}" }
      assert_equal leg_job(compiled), apps&.fetch("job"), compiled
    end
  end

  # A download that follows a wait reads the listing the wait read. Without
  # a token the action asks another service, keyed by the job's runtime
  # token, which may not find what a run's earlier attempt uploaded; with
  # one it reads the run's listing of artifacts, and takes the newest
  # artifact of a name (read at actions/download-artifact v8.0.2's source).
  def test_a_download_that_follows_a_wait_reads_the_listing_of_this_run
    downloads = [CHECK.fetch("steps"), FROM_LEG.dig("runs", "steps")].flat_map { |steps| downloads_after_a_wait(steps) }

    assert_equal 4, downloads.size
    downloads.each do |download|
      assert_equal "${{ github.token }}", download.dig("with", "github-token"), "#{download.inspect} lacks the run's token"
      assert_equal "${{ github.run_id }}", download.dig("with", "run-id"), "#{download.inspect} lacks the current run's id"
    end
  end

  # The download steps that come right after a step that waits.
  private def downloads_after_a_wait(steps)
    steps.each_cons(2).filter_map do |wait, download|
      download if wait["run"].to_s.include?("tasks/ci_plan.rb wait") && download["uses"].to_s.start_with?("actions/download-artifact@")
    end
  end

  # The iOS leg runs a gem's build for a phone, and the stock Ruby it
  # compares an app with, on the Mac's runtime, which the macOS leg builds.
  def test_the_ios_leg_takes_the_macs_runtime_from_the_macos_leg
    taken = CHECK.fetch("steps").find { |step| step["if"].to_s.include?("matrix.leg == 'ios'") && step["uses"] == "./.github/actions/from-leg" }.fetch("with")

    assert_equal ["runtime-arm64-darwin", uploader("arm64-darwin")], taken.values_at("name", "job")
  end

  # The Alpine leg tests the runtime that the x86_64 Linux leg builds.
  def test_the_alpine_leg_takes_the_musl_runtime_from_the_x86_64_linux_leg
    taken = CHECK.fetch("steps").find { |step| step["if"].to_s.include?("matrix.leg == 'alpine-x64'") && step["uses"] == "./.github/actions/from-leg" }.fetch("with")
    musl = LEGS.find { |leg| leg.fetch("leg") == "alpine-x64" }.fetch("musl")

    assert_equal ["runtime-${{ matrix.musl }}", leg_job("x86_64-linux")], taken.values_at("name", "job")
    assert_includes CIPlan::LEGS.fetch("linux-x64"), "runtime-#{musl}"
  end

  # What the step's script, as YAML parsed it, asks of ci_plan.rb for
  # +platform+ alone: its arguments, or nothing when it asks for none.
  private def waits(script, platform)
    out, status = Open3.capture2({ "AUDITS" => platform }, "bash", "-c", "ruby() { printf '%s\\n' \"$*\"; }\n#{script}")
    assert_predicate status, :success?
    out.lines(chomp: true).map do |line|
      _, _, artifact, _, job = line.split(" ", 5)
      [artifact, job]
    end
  end

  # The platforms of the archives the step's script hands to the task.
  private def verified(script)
    out, status = Open3.capture2({ "RUNNER_TEMP" => "/temp", "PLATFORM" => "x64-mingw-ucrt" }, "bash", "-c", "bundle() { printf '%s\\n' \"$@\"; }\n#{script}")
    assert_predicate status, :success?
    out.lines(chomp: true).grep(%r{\A/temp/}).map { |path| File.basename(path, ".tar.gz") }
  end

  private def leg_job(platform)
    "Check (#{LEGS.find { |leg| leg['platform'] == platform }.fetch('name')})"
  end
end
