# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/workflow_pins"

# The pins of actions and reusable workflows: each is written by a task
# from a tag, which GitHub resolves to the commit the tag points to, and
# the gate, offline, refuses a pin that is not the commit recorded for
# its repository. A stand-in answers for GitHub, and no test reaches the
# network.
class WorkflowPinsTest < Minitest::Test
  COMMIT = "d18468e4de9540fa0c3c67c99206486e75879760"
  TAG_OBJECT = "2896245f241b98591c025313ad44dd2bdb0286dc"
  NEWER = "e" * 40
  CHECKOUT = "3d3c42e5aac5ba805825da76410c181273ba90b1"
  CI = ".github/workflows/ci.yml"
  CUTTER = ".config/cutter.yml"
  ACTION = ".github/actions/runtime/action.yml"

  # What GitHub says of each repository's tags.
  class Tags
    attr_reader :asked

    def initialize(tags) = (@tags = tags) && (@asked = [])

    def for(repository)
      Repository.new(@tags.fetch(repository), repository, @asked)
    end

    Repository = Struct.new(:tags, :name, :asked) do
      def tag_commit(tag)
        asked << "#{name}@#{tag}"
        tags.fetch(tag)
      end
    end
  end

  def setup
    @root = Dir.mktmpdir
    workflow = <<~YAML
      jobs:
        version:
          uses: setdef/Cutter/.github/workflows/version.yml@#{COMMIT} # v0.10.4
        build:
          steps:
            - uses: actions/checkout@#{CHECKOUT} # v7.0.1
            - uses: ./.github/actions/passed
            - uses: docker://alpine@sha256:#{'a' * 64}
    YAML
    record = <<~YAML
      setdef/Cutter:
        tag: v0.10.4
        commit: #{COMMIT}
      actions/checkout:
        tag: v7.0.1
        commit: #{CHECKOUT}
    YAML
    write(CI => workflow, WorkflowPins::FILE => record,
          CUTTER => "# $schema=https://raw.githubusercontent.com/setdef/Cutter/#{COMMIT}/schema/cutter.schema.json\n",
          ACTION => "- uses: actions/checkout@#{CHECKOUT} # v7.0.1\n")
    @pins = WorkflowPins.new(root: @root)
  end

  def teardown
    FileUtils.rm_rf(@root)
  end

  def write(files)
    files.each do |path, content|
      FileUtils.mkdir_p(File.dirname(File.join(@root, path)))
      File.write(File.join(@root, path), content)
    end
  end

  def read(path) = File.read(File.join(@root, path))

  def test_pins_that_name_the_commit_recorded_for_their_repository_pass
    assert_empty @pins.problems
  end

  def test_a_tag_objects_sha_is_refused_because_it_is_not_the_recorded_commit
    write(CI => read(CI).gsub(COMMIT, TAG_OBJECT))
    problems = @pins.problems

    assert_equal 1, problems.size
    assert_includes problems.first, CI
    assert_includes problems.first, "setdef/Cutter@#{TAG_OBJECT}"
    assert_includes problems.first, COMMIT
  end

  def test_a_pin_of_a_name_is_refused
    write(ACTION => "- uses: actions/checkout@v7\n")

    assert_includes @pins.problems.first, "actions/checkout@v7"
  end

  def test_a_repository_with_no_record_is_refused_with_the_task_that_records_it
    write(ACTION => "- uses: actions/cache@#{NEWER}\n")
    problem = @pins.problems.first

    assert_includes problem, "actions/cache"
    assert_includes problem, "workflow_pins:pin[actions/cache,TAG]"
  end

  def test_the_schema_pin_of_cutters_settings_is_held_to_the_record
    write(CUTTER => read(CUTTER).sub(COMMIT, TAG_OBJECT))

    assert_includes @pins.problems.first, CUTTER
  end

  def test_pinning_a_tag_records_its_commit_and_moves_every_pin_of_the_repository
    github = Tags.new("setdef/Cutter" => { "v0.11.0" => NEWER })
    commit = @pins.pin("setdef/Cutter", "v0.11.0", github: github.method(:for))

    assert_equal NEWER, commit
    assert_equal ["setdef/Cutter@v0.11.0"], github.asked
    assert_empty WorkflowPins.new(root: @root).problems
    assert_includes read(CI), "version.yml@#{NEWER} # v0.11.0\n"
    assert_includes read(CUTTER), "/setdef/Cutter/#{NEWER}/schema"
    assert_includes read(CI), "actions/checkout@#{CHECKOUT} # v7.0.1\n"
    assert_equal({ "tag" => "v0.11.0", "commit" => NEWER }, YAML.safe_load(read(WorkflowPins::FILE)).fetch("setdef/Cutter"))
  end

  def test_pinning_a_repository_for_the_first_time_adds_its_record_and_a_comment_to_a_bare_pin
    write(ACTION => "- uses: actions/cache/save@v6\n- uses: actions/cache@#{TAG_OBJECT}\n")
    github = Tags.new("actions/cache" => { "v6.1.0" => NEWER })
    @pins.pin("actions/cache", "v6.1.0", github: github.method(:for))

    assert_equal "- uses: actions/cache/save@#{NEWER} # v6.1.0\n- uses: actions/cache@#{NEWER} # v6.1.0\n", read(ACTION)
    assert_empty WorkflowPins.new(root: @root).problems
  end

  def test_a_tag_that_cannot_be_resolved_leaves_the_record_and_the_pins_alone
    github = ->(_repository) { raise GitHubAPI::Error, "answered 404" }

    assert_raises(GitHubAPI::Error) { @pins.pin("actions/checkout", "v9", github:) }
    assert_equal CHECKOUT, YAML.safe_load(read(WorkflowPins::FILE)).dig("actions/checkout", "commit")
  end

  def test_every_pin_in_this_repository_names_the_commit_recorded_for_it
    assert_empty WorkflowPins.new(root: File.expand_path("..", __dir__)).problems
  end
end
