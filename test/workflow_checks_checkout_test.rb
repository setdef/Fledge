# frozen_string_literal: true

require_relative "test_helper"
require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"
require "yaml"

# installed.yml checks a published tag's files, and runs its scripts from a
# second checkout of the workflow's own commit, into checks/, which lists
# only the paths those scripts need, since the tag's checkout holds the
# scripts of its day. A Ruby script that loads a file that checkout leaves
# out stops with a LoadError at its first step, and only a run of the
# workflow showed it (issue 414, whose Android job could build nothing
# for two releases). So the files each such script requires are held to the
# checkout's list, and the Gradle script runs from a folder holding only
# what the list names.
class WorkflowChecksCheckoutTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  WORKFLOW = File.join(ROOT, ".github", "workflows", "installed.yml")
  TRACKED = IO.popen(["git", "ls-files", "-z"], chdir: ROOT, &:read).split("\0")
  SCRIPT = %r{\bchecks/(\.github/scripts/[\w-]+\.rb)}
  REQUIRED = /^\s*require_relative\s+["']([^"']+)["']/

  def test_every_file_a_ruby_script_of_the_checks_requires_is_in_the_checkout_that_holds_it
    scripts = ruby_scripts
    refute_empty scripts

    missing = scripts.flat_map do |job, script, listed|
      required(script).reject { |path| listed.any? { |entry| covers?(entry, path) } }.map { |path| "#{job}: #{script} requires #{path}" }
    end
    assert_empty missing, "required by a script of checks/, missing from its checkout's sparse-checkout"
  end

  def test_the_files_a_script_requires_include_those_the_files_it_requires_load_in_turn
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "tasks"))
      File.write(File.join(dir, "script.rb"), %(require_relative "tasks/first"\n))
      File.write(File.join(dir, "tasks", "first.rb"), %(require_relative "second.rb"\nrequire_relative "../script"\n))
      File.write(File.join(dir, "tasks", "second.rb"), "")

      assert_equal %w[tasks/first.rb tasks/second.rb script.rb], required("script.rb", dir)
    end
  end

  def test_the_gradle_script_runs_from_a_folder_of_only_the_files_its_checkout_lists
    listed = checks_checkouts.fetch("installed-mobile").flat_map { |step| step.dig("with", "sparse-checkout").split("\n").map(&:strip).reject(&:empty?) }
    Dir.mktmpdir do |dir|
      checks = File.join(dir, "checks")
      TRACKED.select { |path| listed.any? { |entry| covers?(entry, path) } }.each do |path|
        FileUtils.mkdir_p(File.dirname(File.join(checks, path)))
        FileUtils.cp(File.join(ROOT, path), File.join(checks, path))
      end
      project = File.join(dir, "Hello-android")
      FileUtils.mkdir_p(project)
      pinned = YAML.safe_load_file(File.join(ROOT, "runtime", "sources.yml")).dig("mobile", "agp")
      File.write(File.join(project, "settings.gradle"), "plugins { id 'com.android.application' version '#{pinned}' }\n")
      File.write(File.join(project, "gradlew"), "#!/bin/sh\necho \"$@\" > \"$(dirname \"$0\")/arguments\"\n")
      File.chmod(0o755, File.join(project, "gradlew"))
      File.write(File.join(project, "gradlew.bat"), "@echo %* > \"%~dp0arguments\"\r\n")
      env = { "RUBYOPT" => nil, "RUBYLIB" => nil, "BUNDLE_GEMFILE" => nil, "GRADLE_RO_DEP_CACHE" => nil, "RUNNER_TEMP" => dir }

      out, status = Open3.capture2e(env, RbConfig.ruby, File.join(checks, ".github", "scripts", "gradle.rb"), project, "assembleDebug", "assembleRelease")

      assert_predicate status, :success?, out
      assert_includes File.read(File.join(project, "arguments")), "assembleRelease"
      assert_path_exists File.join(project, "gradle", "verification-metadata.xml")
    end
  end

  private def checks_checkouts
    YAML.safe_load_file(WORKFLOW, aliases: true).fetch("jobs").to_h do |name, job|
      [name, job.fetch("steps", []).select { |step| step["uses"].to_s.start_with?("actions/checkout@") && step.dig("with", "path") == "checks" }]
    end.reject { |_name, steps| steps.empty? }
  end

  # Each Ruby script a job runs from its checks/ checkout, with the job's
  # name and the paths its checkouts of checks/ list.
  private def ruby_scripts
    jobs = YAML.safe_load_file(WORKFLOW, aliases: true).fetch("jobs")
    checks_checkouts.flat_map do |name, steps|
      listed = steps.flat_map { |step| step.dig("with", "sparse-checkout").to_s.split("\n").map(&:strip).reject(&:empty?) }
      runs = jobs.fetch(name).fetch("steps").filter_map { |step| step["run"] }
      runs.flat_map { |run| run.scan(SCRIPT).flatten }.uniq.map { |script| [name, script, listed] }
    end
  end

  # The files, as paths from +root+, that +script+ requires, and those
  # they require, as require_relative names them.
  private def required(script, root = ROOT, seen = [])
    path = File.expand_path(script, root)
    File.read(path).scan(REQUIRED).flatten.flat_map do |name|
      file = File.expand_path(name.end_with?(".rb") ? name : "#{name}.rb", File.dirname(path))
      relative = file.delete_prefix("#{root}/")
      next [] if seen.include?(relative)

      seen << relative
      File.exist?(file) ? [relative, *required(relative, root, seen)] : [relative]
    end
  end

  private def covers?(listed, path)
    path == listed || path.start_with?("#{listed.chomp('/')}/")
  end
end
