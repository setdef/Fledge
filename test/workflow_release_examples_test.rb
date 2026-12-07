# frozen_string_literal: true

require_relative "test_helper"
require "yaml"
require_relative "../tasks/release_examples"

# The workflows that carry the example apps into a release: ci.yml's jobs stage
# each platform's examples, release.yml checks and attaches them, and
# installed.yml leaves them out of the runtimes' sums.
class WorkflowReleaseExamplesTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def test_every_desktop_build_job_stages_its_examples_and_uploads_them_by_platform
    builds = jobs("ci.yml").select { |name, _| name.start_with?("build-") && !name.start_with?("build-pop-") }

    assert_equal 7, builds.values.sum { |job| (job.dig("strategy", "matrix", "include") || []).size }
    builds.each do |name, job|
      assert(runs(job).any? { |run| run.include?("release_examples.rb stage-desktop") }, "#{name} stages no examples")
      upload = uploads(job).find { |with| with["name"] == "example-${{ matrix.platform }}" }

      refute_nil upload, "#{name} uploads no example-PLATFORM"
      assert_equal "release-examples", upload["path"]
    end
  end

  # Pop, built apart from the Build jobs because its engine takes long to
  # compile, stages and uploads what only it makes, on each platform that
  # carries it, and every platform whose Build job does not make Pop is a
  # platform that has no Pop job.
  def test_pop_is_built_staged_and_uploaded_by_a_job_of_its_own_on_each_platform_that_carries_it
    pops = jobs("ci.yml").select { |name, _| name.start_with?("build-pop-") }
    platforms = pops.values.flat_map { |job| job.dig("strategy", "matrix", "include").map { |leg| leg["platform"] } }

    assert_equal ReleaseExamples::OWN_JOB, %w[lota_pop]
    assert_equal %w[aarch64-linux aarch64-mingw-ucrt arm64-darwin x64-mingw-ucrt x86_64-linux], platforms.sort
    assert_equal platforms.sort, Fledge::Platform.names.reject { |name| ReleaseExamples::NOT_BUILT_ON.fetch("lota_pop").include?(name) }.sort
    pops.each do |name, job|
      assert(runs(job).any? { |run| run.include?("fledge build -o dist examples/lota_pop") }, "#{name} does not build Pop")
      assert(runs(job).any? { |run| run.include?("release_examples.rb stage-own-job") }, "#{name} does not stage Pop")
      refute(runs(job).any? { |run| run.include?("release_examples.rb stage-desktop") }, "#{name} stages the Build job's examples")
      assert_includes uploads(job).map { |with| with["name"] }, "apps-pop-${{ matrix.platform }}"
      assert_includes uploads(job).map { |with| with["name"] }, "example-pop-${{ matrix.platform }}"
    end
  end

  # Delivery plays Pop from the artifact Pop's job uploads, and starts
  # only once that job has finished.
  def test_each_delivery_job_that_plays_pop_waits_for_pops_job_and_downloads_its_apps
    %w[arm64-darwin x86_64-linux aarch64-linux x64-mingw-ucrt aarch64-mingw-ucrt].zip(
      %w[delivery-games-arm64-darwin delivery-games-x86_64-linux delivery-games-aarch64-linux delivery-windows-x64-mingw-ucrt delivery-windows-aarch64-mingw-ucrt]
    ).each do |platform, name|
      job = jobs("ci.yml").fetch(name)

      assert_includes Array(job["needs"]), "build-pop-#{platform}", "#{name} does not wait for Pop's job"
      assert(job.fetch("steps").any? { |step| step.dig("with", "name") == "apps-pop-${{ matrix.platform }}" }, "#{name} does not download Pop's apps")
    end
  end

  # A release carries Focus Timer and Pop (issue 154), so the Build job
  # leaves Focus Timer in dist, Pop's job leaves Pop in the dist of that job, where
  # Delivery and the staging read them, and a Delivery job runs each on
  # every platform that carries it. Focus Timer's x64 Windows app
  # carries Microsoft's Visual C++ runtime, so that build stays outside
  # dist.
  def test_focus_timer_and_pop_are_built_into_dist_and_delivered_on_every_platform_that_carries_them
    steps = jobs("ci.yml").fetch("build-arm64-darwin").fetch("steps").filter_map { |step| step["run"] }.join("\n")

    assert_includes steps, "fledge build -o dist examples/libui_app"
    refute_includes steps, "examples/lota_pop", "Pop has a job of its own"
    refute_match(/libui-example|lota-pop"/, steps)
    windows = jobs("ci.yml").fetch("build-x64-mingw-ucrt").fetch("steps").filter_map { |step| step["run"] }.join("\n")
    assert_includes windows, 'fledge build -o "$(cygpath -w "$probe")" examples/libui_app'

    {
"delivery-games-arm64-darwin" => %w[deliver-focus-timer.sh deliver-pop.sh],
"delivery-games-x86_64-linux" => %w[deliver-focus-timer.sh deliver-pop.sh],
"delivery-games-aarch64-linux" => %w[deliver-focus-timer.sh deliver-pop.sh],
"delivery-windows-x64-mingw-ucrt" => %w[deliver-pop.ps1],
"delivery-windows-aarch64-mingw-ucrt" => %w[deliver-pop.ps1],
}.each do |name, scripts|
      run = runs(jobs("ci.yml").fetch(name)).join("\n")
      scripts.each { |script| assert_includes run, script, "#{name} does not run #{script}" }
    end
  end

  # The runners of Windows have no GPU, and the OpenGL in System32 is 1.1,
  # which Lota's renderer cannot use, so Pop's window was 0x0 and its loop
  # never ran (issue 163). Each Windows Delivery job gathers Mesa's
  # software OpenGL before the Pop step and hands that step its folder.
  def test_the_windows_delivery_jobs_give_pop_mesas_software_opengl_before_its_step
    %w[delivery-windows-x64-mingw-ucrt delivery-windows-aarch64-mingw-ucrt].each do |name|
      steps = jobs("ci.yml").fetch(name).fetch("steps")
      pop = steps.index { |step| step["run"].to_s.include?("deliver-pop.ps1") }
      mesa = steps.index { |step| ["Download Mesa's OpenGL for Pop", "Gather Mesa's OpenGL for Pop"].include?(step["name"]) }

      refute_nil pop, "#{name} runs no Pop step"
      refute_nil mesa, "#{name} gathers no Mesa"
      assert_operator mesa, :<, pop, "#{name} gathers Mesa after Pop's step"
      assert_includes steps[pop]["run"], '-Mesa "$env:RUNNER_TEMP/mesa"'
    end
    download = jobs("ci.yml").fetch("delivery-windows-x64-mingw-ucrt").fetch("steps").find { |step| step["name"] == "Download Mesa's OpenGL for Pop" }

    assert_match(/\A\h{64}\z/, download.dig("env", "MESA_SHA256"))
    assert_includes download["run"], "Get-FileHash"
    msys2 = jobs("ci.yml").fetch("delivery-windows-aarch64-mingw-ucrt").fetch("steps").select { |step| step["uses"].to_s.start_with?("msys2/setup-msys2@") }

    refute_empty msys2
    msys2.each { |step| assert_match(/@\h{40}\z/, step["uses"]) }
  end

  def test_the_musl_jobs_stage_inside_the_container_that_built_them_and_know_their_platform
    job = jobs("ci.yml").fetch("build-musl")
    docker = runs(job).find { |run| run.include?("docker run") }

    assert_includes docker, 'PLATFORM="${{ matrix.platform }}"'
    assert_includes docker, 'ruby tasks/release_examples.rb stage-desktop dist release-examples "$PLATFORM"'
  end

  def test_one_android_job_and_the_ios_job_stage_the_phone_examples
    android = jobs("ci.yml").fetch("mobile-apps-android")
    ios = jobs("ci.yml").fetch("mobile-apps-ios")

    assert(android.fetch("steps").any? { |step| step["run"].to_s.include?("release_examples.rb stage-android tmp/mobile-parity/android/apks") && step["if"] == "matrix.target == 'google_apis'" })
    assert(android.fetch("steps").any? { |step| step.dig("with", "name") == "example-android" && step["if"] == "matrix.target == 'google_apis'" })
    assert(runs(ios).any? { |run| run.include?("release_examples.rb stage-ios tmp/mobile-parity/ios/projects") })
    assert(uploads(ios).any? { |with| with["name"] == "example-ios" })
  end

  # A staged example is uploaded only after the step that runs the app
  # in an emulator or a Simulator passed, so that a release carries what
  # was delivered.
  def test_the_phone_examples_are_staged_after_the_apps_ran
    { "mobile-apps-android" => "mobile_parity.rb android\n", "mobile-apps-ios" => "mobile_parity.rb ios " }.each do |name, ran|
      steps = jobs("ci.yml").fetch(name).fetch("steps")
      ran_at = steps.index { |step| step["run"].to_s.include?(ran) || step.dig("with", "script").to_s.include?(ran) }
      staged_at = steps.index { |step| step["run"].to_s.include?("release_examples.rb") }

      refute_nil ran_at, "#{name} runs no app"
      assert_operator staged_at, :>, ran_at, "#{name} stages before its apps ran"
    end
  end

  # Cutter's release, from ci.yml's release-files job, and release.yml's,
  # each take the examples from the run that built the runtimes, and
  # gather them with tasks/release_files.rb, which checks they are
  # exactly the release's.
  def test_each_release_takes_the_examples_from_the_run_that_built_the_runtimes_and_checks_them
    [jobs("ci.yml").fetch("release-files"), jobs("release.yml").fetch("check")].each do |job|
      steps = job.fetch("steps")
      runtimes = steps.find { |step| step.dig("with", "pattern") == "runtime-*" }
      examples = steps.find { |step| step.dig("with", "pattern") == "example-*" }
      gather = steps.find { |step| step["run"].to_s.include?("ruby tasks/release_files.rb") }

      assert(runtimes.dig("with", "run-id") == examples.dig("with", "run-id"), "the examples come from another run than the runtimes")
      assert_equal true, examples.dig("with", "merge-multiple")
      refute_nil gather
      assert_operator steps.index(gather), :>, steps.index(examples)
    end
  end

  def test_release_yml_publishes_every_file_it_gathered_with_their_sums
    steps = jobs("release.yml").fetch("release").fetch("steps")
    create = steps.find { |step| step["run"].to_s.include?("gh release create") }.fetch("run")

    assert(steps.any? { |step| step["run"].to_s.include?("sha256sum --strict -c SHA256SUMS") })
    assert_includes create, "release/*"
  end

  def test_installed_yml_checks_every_file_of_the_release_against_its_sums
    download = jobs("installed.yml").fetch("sums").fetch("steps").find { |step| step["run"].to_s.include?("gh release download") }.fetch("run")

    assert_includes download, "sha256sum --strict -c SHA256SUMS"
    assert_includes download, "RuntimeBuilder.release_assets"
  end

  private def jobs(file) = YAML.safe_load_file(File.join(ROOT, ".github", "workflows", file), aliases: true).fetch("jobs")

  private def runs(job) = job.fetch("steps").filter_map { |step| step["run"] }

  private def uploads(job)
    job.fetch("steps").select { |step| step["uses"].to_s.start_with?("actions/upload-artifact@") }.map { |step| step.fetch("with") }
  end
end
