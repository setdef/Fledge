# frozen_string_literal: true

require_relative "test_helper"
require "digest"
require "fileutils"
require "open3"
require "tmpdir"
require "yaml"

# installed.yml, which runs on every published tag, installs Fledge from
# the release's archive: the app the release publishes for the platform,
# checked against the release's SHA256SUMS, and runs that app.
class WorkflowInstalledTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  # RubyGems.org's gem holds the app. A gem from git or a folder would be
  # Fledge's source.
  def test_no_page_takes_fledge_from_its_source
    %w[README.md README.rdoc docs/tutorial.md].each do |page|
      refute_match(/gem "fledge",.*\b(?:git|github|path):/, File.read(File.join(ROOT, page)), page)
    end
  end

  def test_no_job_puts_fledge_in_a_gemfile_or_installs_a_gem_of_it
    text = File.read(File.join(ROOT, ".github", "workflows", "installed.yml"))

    refute_match(/gem "fledge"|bundle exec fledge|gem install .*fledge/, text)
    assert_empty workflow.fetch("jobs").keys & %w[gem installed-gem]
  end

  def test_every_job_that_checks_a_tag_is_one_the_passing_run_waits_for
    jobs = workflow.fetch("jobs")

    assert_equal jobs.keys - %w[tag passed], jobs.dig("passed", "needs") - %w[tag]
  end

  def test_the_package_managers_workflow_builds_hello_with_the_app_of_the_release
    jobs = YAML.safe_load_file(File.join(ROOT, ".github", "workflows", "package-managers.yml")).fetch("jobs")
    steps = jobs.dig("build", "steps")

    assert(steps.any? { |step| step["run"].to_s.include?("install-fledge-app.sh") })
    refute(steps.any? { |step| step["run"].to_s.match?(/Gemfile|bundle/) })
  end

  # Served by a stand-in for gh, the script puts the app's folder on the
  # job's PATH and prints nothing it needs.
  def test_the_script_installs_the_app_the_release_publishes
    output, status, path = run_install_script

    assert_predicate status, :success?, output
    assert_match(/fledge-x86_64-linux\n\z/, path)
  end

  def test_the_script_refuses_an_archive_that_is_not_the_one_the_release_lists
    output, status, path = run_install_script(sum: "0" * 64)

    refute_predicate status, :success?, output
    assert_equal "", path, "the script put an unchecked app on the PATH"
  end

  def test_the_script_refuses_a_release_whose_sums_do_not_list_the_archive
    output, status, = run_install_script(listed: false)

    refute_predicate status, :success?, output
    assert_includes output, "SHA256SUMS of v0.19.1 lists no fledge-x86_64-linux.tar.gz"
  end

  def test_the_script_refuses_an_app_of_another_version
    output, status, = run_install_script(version: "0.19.0")

    refute_predicate status, :success?, output
    assert_includes output, "printed 'fledge 0.19.0', not 'fledge 0.19.1'"
  end

  # The script's run for v0.19.1 on x86-64 Linux, against a release of one
  # archive, whose app prints +version+, and a SHA256SUMS that lists its
  # SHA-256, or +sum+, or nothing when it is not +listed+. Returns the
  # output, the status, and what the script wrote to GITHUB_PATH.
  private def run_install_script(version: "0.19.1", sum: nil, listed: true)
    Dir.mktmpdir do |dir|
      release = File.join(dir, "release")
      app = File.join(dir, "app", "fledge-x86_64-linux")
      FileUtils.mkdir_p([release, app, File.join(dir, "bin")])
      File.write(File.join(app, "fledge"), "#!/bin/sh\necho 'fledge #{version}'\n")
      File.chmod(0o755, File.join(app, "fledge"))
      archive = File.join(release, "fledge-x86_64-linux.tar.gz")
      # GNU tar reads a drive letter's colon as a host, so tar gets relative paths.
      _, tar = Open3.capture2e("tar", "-czf", "release/fledge-x86_64-linux.tar.gz", "-C", "app", "fledge-x86_64-linux", chdir: dir)
      raise "tar failed" unless tar.success?

      File.write(File.join(release, "SHA256SUMS"), listed ? "#{sum || Digest::SHA256.file(archive).hexdigest}  fledge-x86_64-linux.tar.gz\n" : "#{'0' * 64}  fledge-runtime-0.19.1-x86_64-linux.tar.gz\n")
      File.write(File.join(dir, "bin", "gh"), "#!/bin/sh\ncp \"$RELEASE\"/* .\n")
      File.chmod(0o755, File.join(dir, "bin", "gh"))
      env = {
        "GITHUB_REPOSITORY" => "setdef/Fledge",
        "GITHUB_PATH" => File.join(dir, "path"),
        "RELEASE" => release,
        "PATH" => [File.join(dir, "bin"), ENV.fetch("PATH")].join(File::PATH_SEPARATOR),
      }
      FileUtils.touch(env["GITHUB_PATH"])
      output, status = Open3.capture2e(env, "bash", File.join(ROOT, ".github", "scripts", "install-fledge-app.sh"), "v0.19.1", "x86_64-linux", File.join(dir, "installed"))
      [output, status, File.read(env["GITHUB_PATH"])]
    end
  end

  private def workflow
    YAML.safe_load_file(File.join(ROOT, ".github", "workflows", "installed.yml"))
  end
end
