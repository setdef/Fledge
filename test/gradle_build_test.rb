# frozen_string_literal: true

require "stringio"
require "tmpdir"
require "yaml"
require_relative "test_helper"
require_relative "../tasks/gradle_build"

# How CI runs a Gradle build (tasks/gradle_build.rb): the one rule for a
# second try, what a failed build reports, and the arguments and
# verification metadata a build takes from tasks/gradle_dependencies.rb.
class GradleBuildTest < Minitest::Test
  # A Gradle build that failed is reported by what Gradle's --info log
  # says of each repository's answers, a 404 as "Resource missing" and
  # any other refusal with its status, then by Gradle's own failure, so
  # that a "Could not find" shows which answer it stood for.
  def test_a_failed_gradle_build_is_reported_by_its_repositories_answers_and_its_failure
    log = <<~LOG
      Initialized native services in: /home/runner/.gradle/native
      Resource missing. [HTTP GET: https://dl.google.com/dl/android/maven2/com/google/guava/guava/33.4.0-jre/guava-33.4.0-jre.pom]
      Resource missing. [HTTP GET: https://repo.maven.apache.org/maven2/com/google/guava/guava/33.4.0-jre/guava-33.4.0-jre.pom]
      Failed to get resource: GET. [HTTP 429: https://repo.maven.apache.org/maven2/org/ow2/asm/asm/9.9/asm-9.9.pom)]
      Resolve mutations for :app:compileJava (Thread[included builds,5,main]) started.

      FAILURE: Build failed with an exception.

      * What went wrong:
         > Could not find com.google.guava:guava:33.4.0-jre.

      BUILD FAILED in 9s
      Watched directory hierarchies: []
    LOG

    assert_equal <<~REPORT.chomp, GradleBuild.failure(log)
      Resource missing. [HTTP GET: https://dl.google.com/dl/android/maven2/com/google/guava/guava/33.4.0-jre/guava-33.4.0-jre.pom]
      Resource missing. [HTTP GET: https://repo.maven.apache.org/maven2/com/google/guava/guava/33.4.0-jre/guava-33.4.0-jre.pom]
      Failed to get resource: GET. [HTTP 429: https://repo.maven.apache.org/maven2/org/ow2/asm/asm/9.9/asm-9.9.pom)]
      FAILURE: Build failed with an exception.

      * What went wrong:
         > Could not find com.google.guava:guava:33.4.0-jre.

      BUILD FAILED in 9s
    REPORT
  end

  # Some of GitHub's runners were answered 404 for modules Maven Central
  # holds, which Gradle reports at once and does not cache (issue 27), so
  # a build whose log says a repository answered "Resource missing" runs
  # once more, and no other failure does.
  def test_a_build_that_a_repository_answered_404_runs_once_more
    Dir.mktmpdir do |dir|
      log = File.join(dir, "gradle.log")
      runs = 0
      built = GradleBuild.with_a_second_try(log, step: "Gradle build of Test App", out: StringIO.new) do
        runs += 1
        File.write(log, (runs == 1) ? "Resource missing. [HTTP GET: https://repo.maven.apache.org/maven2/a.pom]\nBUILD FAILED in 9s\n" : "BUILD SUCCESSFUL in 9s\n", mode: "a")
        runs == 2
      end

      assert built
      assert_equal 2, runs
      assert_includes File.read(log), "Resource missing", "the first try's log is kept"
    end
  end

  # A second try that passes leaves nothing else in a job's log (issue
  # 27), so the line says which step, and why, before the try runs.
  def test_the_second_try_is_announced_before_it_runs_with_the_step_and_what_the_first_try_failed_with
    Dir.mktmpdir do |dir|
      log = File.join(dir, "gradle.log")
      out = StringIO.new
      runs = 0
      announced = nil
      GradleBuild.with_a_second_try(log, step: "Gradle build of Test App", out:) do
        runs += 1
        announced = out.string.dup if runs == 2
        File.write(log, (runs == 1) ? "info\nResource missing. [HTTP GET: https://repo.maven.apache.org/maven2/a.pom]\nBUILD FAILED\n" : "BUILD SUCCESSFUL\n", mode: "a")
        runs == 2
      end

      assert_equal "Gradle build of Test App: the first try failed with a 404 (Resource missing. [HTTP GET: https://repo.maven.apache.org/maven2/a.pom]); running it once more\n",
        announced
      assert_equal announced, out.string, "one line, and no other"
    end
  end

  def test_a_build_that_passes_the_first_time_or_is_not_run_again_prints_no_such_line
    Dir.mktmpdir do |dir|
      log = File.join(dir, "gradle.log")
      out = StringIO.new
      GradleBuild.with_a_second_try(log, step: "Gradle build of Test App", out:) { true }
      GradleBuild.with_a_second_try(log, step: "Gradle build of Test App", out:) do
        File.write(log, "Failed to get resource: GET. [HTTP 429: x]\n")
        false
      end

      assert_empty out.string
    end
  end

  def test_a_build_that_failed_for_another_reason_or_twice_is_not_run_again
    Dir.mktmpdir do |dir|
      log = File.join(dir, "gradle.log")
      runs = 0
      refute(GradleBuild.with_a_second_try(log, step: "Gradle build of Test App", out: StringIO.new) do
        runs += 1
        File.write(log, "Failed to get resource: GET. [HTTP 429: x]\nBUILD FAILED\n")
        false
      end)
      assert_equal 1, runs

      File.write(log, "")
      runs = 0
      refute(GradleBuild.with_a_second_try(log, step: "Gradle build of Test App", out: StringIO.new) do
        runs += 1
        File.write(log, "Resource missing. [HTTP GET: x]\n", mode: "a")
        false
      end)
      assert_equal 2, runs

      File.write(log, "")
      runs = 0
      assert(GradleBuild.with_a_second_try(log, step: "Gradle build of Test App", out: StringIO.new) { runs += 1 })
      assert_equal 1, runs
    end
  end

  # A build with a read-only dependency cache runs --offline, and the
  # project's dependencies are checked against the metadata CI keeps for
  # the template's (tasks/gradle_dependencies.rb), whichever way it runs.
  def test_a_build_runs_offline_when_a_read_only_cache_holds_the_dependencies_and_with_the_metadata_in_the_project
    pinned = YAML.safe_load_file(File.join(GradleDependencies::ROOT, "runtime", "sources.yml")).dig("mobile", "agp")
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "settings.gradle"), "plugins { id 'com.android.application' version '#{pinned}' }\n")
      File.write(File.join(dir, "gradlew"), "#!/bin/sh\necho \"$@\" > \"$(dirname \"$0\")/arguments\"\n")
      File.chmod(0o755, File.join(dir, "gradlew"))
      File.write(File.join(dir, "gradlew.bat"), "@echo %* > \"%~dp0arguments\"\r\n")
      log = File.join(dir, "gradle.log")

      with_environment("GRADLE_RO_DEP_CACHE" => File.join(dir, "store")) do
        assert GradleBuild.build(dir, "assembleDebug", log:, out: StringIO.new)
      end

      assert_includes File.read(File.join(dir, "arguments")), "--offline"
      assert_includes File.read(File.join(dir, "arguments")), "assembleDebug"
      assert_path_exists File.join(dir, "gradle", "verification-metadata.xml")
    end
  end

  def test_a_build_with_no_read_only_cache_may_reach_the_repositories
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "settings.gradle"), "plugins { id 'com.android.application' version '1.0.0' }\n")
      File.write(File.join(dir, "gradlew"), "#!/bin/sh\necho \"$@\" > \"$(dirname \"$0\")/arguments\"\n")
      File.chmod(0o755, File.join(dir, "gradlew"))
      File.write(File.join(dir, "gradlew.bat"), "@echo %* > \"%~dp0arguments\"\r\n")

      with_environment("GRADLE_RO_DEP_CACHE" => nil) do
        assert GradleBuild.build(dir, "assembleDebug", log: File.join(dir, "gradle.log"), out: StringIO.new)
      end

      refute_includes File.read(File.join(dir, "arguments")), "--offline"
      refute_path_exists File.join(dir, "gradle", "verification-metadata.xml"), "a plugin the metadata does not list is not checked against it"
    end
  end

  private def with_environment(changes)
    saved = changes.keys.to_h { |name| [name, ENV.fetch(name, nil)] }
    changes.each { |name, value| ENV[name] = value }
    yield
  ensure
    saved.each { |name, value| ENV[name] = value }
  end
end
