# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# A job's needs cannot name one leg of a matrix, so a job that needs a
# runtime job waits for every runtime that job builds. The iOS runtime
# takes a Mac a quarter of an hour, so a job that needs only the Android
# runtime must not wait for it, and one that needs only the iOS runtime
# must not wait for the Android runtime. A Mac is the scarcest runner, so
# a job that runs only on Macs must not wait for a runtime that another
# system's job builds.
class WorkflowRuntimeNeedsTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  MOBILE = /\Aruntime-mobile/

  def test_a_job_needs_a_runtime_job_only_for_runtimes_it_downloads_where_it_matters
    refute_empty mobile_jobs
    jobs.each do |id, job|
      next if job.key?("uses")

      Array(job["needs"]).select { |needed| needed.match?(MOBILE) || (mac?(job) && needed.start_with?("runtime")) }.each do |needed|
        extra = uploaded(jobs.fetch(needed)) - downloaded(job)

        assert_empty extra, "#{id} needs #{needed}, which builds #{extra.join(', ')}, and does not download it"
      end
    end
  end

  def test_each_mobile_runtime_has_a_job_of_its_own
    assert_equal [%w[android], %w[ios]], mobile_jobs.map { |_, job| uploaded(job).map { |name| name.delete_prefix("runtime-") } }.sort
  end

  private def mac?(job)
    systems = Array(job.dig("strategy", "matrix", "include")).filter_map { |entry| entry["os"] }

    !systems.empty? && systems.all? { |system| system.start_with?("macos") }
  end

  private def mobile_jobs = jobs.select { |id, _| id.match?(MOBILE) }

  private def jobs
    @jobs ||= YAML.safe_load_file(File.join(ROOT, ".github", "workflows", "ci.yml"), aliases: true).fetch("jobs")
  end

  # The artifacts a job uploads, named runtime-PLATFORM, for each
  # platform of its matrix.
  private def uploaded(job)
    names(job, "actions/upload-artifact@").select { |name| name.start_with?("runtime-") }
  end

  # The artifacts a job downloads: those it names, and every runtime for
  # a pattern.
  private def downloaded(job)
    all = jobs.reject { |_, other| other.key?("uses") }.values.flat_map { |other| uploaded(other) }.uniq
    names(job, "actions/download-artifact@").flat_map { |name| name.include?("*") ? all.select { |built| File.fnmatch?(name, built) } : [name] }
  end

  private def names(job, action)
    platforms = platforms(job)
    job.fetch("steps").select { |step| step["uses"].to_s.start_with?(action) }.flat_map do |step|
      name = step.dig("with", "name") || step.dig("with", "pattern") or next []

      platforms.map { |platform| name.gsub("${{ matrix.platform }}", platform) }
    end
  end

  private def platforms(job)
    matrix = job.dig("strategy", "matrix") or return [""]

    named = Array(matrix["platform"]) | Array(matrix["include"]).filter_map { |entry| entry["platform"] }
    named.empty? ? [""] : named
  end
end
