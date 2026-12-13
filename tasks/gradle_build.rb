# frozen_string_literal: true

require "fileutils"
require_relative "gradle_dependencies"

# Runs a Gradle build as CI runs every one: with the project's own
# wrapper, logging at --info, with one rule for a second try, and with
# what went wrong printed when it failed. It loads nothing of Fledge's
# but tasks/gradle_dependencies.rb, so that .github/scripts/gradle.rb can
# run it from a checkout of those two files and the runtime/ files that
# one reads, as installed.yml's Android job does.
module GradleBuild
  # Builds +tasks+ in +project+ with the project's own Gradle wrapper,
  # logging at --info to +log+, as .with_a_second_try runs it,
  # and answers whether it succeeded. A build that failed has what
  # went wrong printed to +out+ (.failure). The workflows' own
  # Gradle steps run it through .github/scripts/gradle.rb, so that the
  # one rule for a second try is held here.
  def self.build(project, *tasks, log:, out: $stdout)
    FileUtils.mkdir_p(File.dirname(log))
    gradlew = File.join(project, Gem.win_platform? ? "gradlew.bat" : "gradlew")
    GradleDependencies.verify(project)
    succeeded = with_a_second_try(log, step: "Gradle #{tasks.join(' ')} of #{File.basename(project)}", out:) do
      system(gradlew, "--no-daemon", "--info", *GradleDependencies.offline_arguments, "--project-dir", project, *tasks, out: [log, "a"], err: %i[child out])
    end
    out.puts failure(File.read(log)) unless succeeded
    succeeded
  end

  # Runs the Gradle build the block runs, which appends its --info
  # output to +log+ and answers whether it succeeded, and runs it once
  # more when it failed and its log shows a repository answered 404
  # ("Resource missing", as .failure reads it). Some CI runners
  # were answered 404 for modules Maven Central holds, which Gradle
  # reports at once and does not cache, so the second build, in the
  # same Gradle home with what the first fetched, asks again and passes. Any
  # other failure is final, and so is a second 404.
  #
  # A second try that passes leaves nothing else in a job's log, since
  # the --info output goes to +log+, so one line goes to +out+ before
  # the second try runs: the +step+, the status the first try failed
  # with, and the line of the answer.
  def self.with_a_second_try(log, step:, out: $stdout)
    return true if yield

    answer = File.read(log).lines(chomp: true).find { |line| line.start_with?("Resource missing. ") }
    return false unless answer

    out.puts "#{step}: the first try failed with a 404 (#{answer}); running it once more"
    yield
  end

  # What Gradle's --info +log+ says of a build that failed: each answer
  # a repository gave that was not the file, as Gradle logs it
  # (ApacheCommonsHttpClient#processResponse, "Resource missing" for a
  # 404, which alone Gradle reports as "Could not find", and "Failed to
  # get resource" with any other status), then Gradle's own account of
  # the failure, from "FAILURE:" to "BUILD FAILED".
  def self.failure(log)
    lines = log.lines(chomp: true)
    answers = lines.grep(/\A(?:Resource missing\.|Failed to get resource:) /)
    from = lines.index { |line| line.start_with?("FAILURE: ") }
    to = lines.rindex { |line| line.start_with?("BUILD FAILED") }
    account = (from && to) ? lines[from..to] : lines.last(40)
    [*answers, *account].join("\n")
  end
end
