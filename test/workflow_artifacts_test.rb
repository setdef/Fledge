# frozen_string_literal: true

require_relative "test_helper"
require "yaml"
require_relative "../tasks/runtime_builder"

# What CI's artifacts are named: ci.yml's release-files job and release.yml
# each download every artifact of a run named runtime-*, and refuse
# anything among them that is not a release asset. So an artifact named
# so holds release assets and nothing else, whatever else a job keeps.
class WorkflowArtifactsTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  # Where a runtime job leaves its release assets.
  ASSETS = "tmp/runtime/fledge-runtime-"

  def test_an_artifact_named_as_a_runtime_holds_only_release_assets
    named = uploads("ci.yml").select { |upload| upload.fetch("name").start_with?("runtime-") }

    refute_empty named
    named.each do |upload|
      assert upload.fetch("path").start_with?(ASSETS),
        "#{upload.fetch('name')} uploads #{upload.fetch('path')}, which is no release asset; name it otherwise, " \
          "or the pin and the release take it for one"
    end
  end

  # A runtime build leaves the record of its key beside its archive
  # (RuntimeBuilder#key_path), which the build reuses and no release
  # publishes. The upload's patterns take, of each platform's work folder,
  # exactly the files a release publishes for it, its copyleft runtime's
  # among them where it has one (RuntimeBuilder.released).
  def test_a_runtime_upload_takes_the_releases_files_of_its_platform_and_not_its_key_record
    named = uploads("ci.yml").select { |upload| upload.fetch("name").start_with?("runtime-") }

    [*Fledge::Platform.names, *RuntimeBuilder::Mobile::PLATFORMS.keys].each do |platform|
      builders = RuntimeBuilder.released(platform)
      published = builders.flat_map { |builder| builder.assets.values }
      folder = [*published, *builders.map { |builder| File.basename(builder.key_path) }]

      named.each do |upload|
        include, exclude = upload.fetch("path").gsub(/\${{ (?:matrix|inputs)\.platform }}/, platform).lines(chomp: true).partition { |line| !line.start_with?("!") }
        taken = folder.select do |name|
          path = File.join("tmp/runtime", name)
          include.any? { |glob| File.fnmatch?(glob, path) } && exclude.none? { |glob| File.fnmatch?(glob.delete_prefix("!"), path) }
        end
        assert_equal published.sort, taken.sort, "#{upload.fetch('name')} takes #{taken.sort} of #{platform}'s work folder"
      end
    end
  end

  # A leg that fails keeps its runtime builds' logs, under a name the
  # pin and the release do not download: a leg that fails once and
  # passes when run again leaves them in the run for good.
  def test_a_legs_logs_are_kept_under_a_name_of_their_own
    logs = uploads("ci.yml").select { |upload| upload.fetch("path").lines(chomp: true).any? { |line| line.end_with?("/logs") } }

    refute_empty logs
    logs.each { |upload| assert_match(/\Alogs-/, upload.fetch("name")) }
  end

  # The uploads of the workflow +name+, and of the actions in
  # .github/actions, which ci.yml's legs run.
  private def uploads(name)
    workflow = YAML.load_file(File.join(ROOT, ".github", "workflows", name), aliases: true)
    actions = Dir[File.join(ROOT, ".github", "actions", "*", "action.yml")].flat_map { |path| YAML.load_file(path).dig("runs", "steps") }
    (workflow.fetch("jobs").values.flat_map { |job| job.fetch("steps", []) } + actions)
      .select { |step| step["uses"].to_s.start_with?("actions/upload-artifact@") }.map { |step| step.fetch("with") }
  end
end
