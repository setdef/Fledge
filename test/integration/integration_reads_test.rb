# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/integration_reads"
require_relative "../../tasks/fast_check"
require "open3"

# That no integration test reads a path the fast check leaves them unrun
# for (FastCheck::UNREAD), found from the code the tests run
# (test/support/integration_reads.rb), and that the search finds the
# reads that #424 named.
class IntegrationReadsTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)

  # The files that say what the check leaves unrun and how this test
  # finds a read; their strings name the files they list.
  APART = %w[tasks/fast_check.rb test/integration/fast_check_test.rb test/integration/integration_reads_test.rb test/support/integration_reads.rb].freeze

  def setup
    @root = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@root)
  end

  # A repository holding +files+ (path => text), committed.
  def repository(files)
    files.each do |path, text|
      FileUtils.mkdir_p(File.dirname(File.join(@root, path)))
      File.write(File.join(@root, path), text)
    end
    [%w[init --quiet], %w[add --all], %w[-c user.name=Fledge -c user.email=fledge@example.com commit --quiet -m files]].each do |arguments|
      _out, err, status = Open3.capture3("git", *arguments, chdir: @root)
      assert_predicate status, :success?, err
    end
  end

  def reads(apart: [])
    IntegrationReads.new(root: @root, apart:)
  end

  def a_repository
    repository(
      "test/test_helper.rb" => "1\n",
      "test/integration/a_test.rb" => <<~RUBY,
        require_relative "../../tasks/helper"
        # docs/commented.md
        SCRIPT = File.join(ROOT, ".github", "scripts", "run.sh")
        File.read("docs/guide.md")
      RUBY
      "tasks/helper.rb" => "File.read(\"notes.txt\")\n",
      "tasks/unreached.rb" => "File.read(\"docs/hidden.md\")\n",
      ".github/scripts/run.sh" => "cat config/app.yml\n",
      "docs/guide.md" => "1\n", "docs/hidden.md" => "1\n", "docs/commented.md" => "1\n", "docs/other.md" => "1\n",
      "config/app.yml" => "1\n", "notes.txt" => "1\n"
    )
  end

  def test_a_test_that_names_a_path_reads_it
    a_repository

    assert_equal ["test/integration/a_test.rb:4: File.read(\"docs/guide.md\")"], reads.readers("docs/guide.md")
  end

  def test_a_test_that_names_a_folder_reads_a_path_in_it_with_the_folder_in_the_string
    a_repository

    assert_equal ["test/integration/a_test.rb:4: File.read(\"docs/guide.md\")"], reads.readers("docs/")
  end

  def test_a_file_a_test_requires_is_searched_too
    a_repository

    assert_equal ["tasks/helper.rb:1: File.read(\"notes.txt\")"], reads.readers("notes.txt")
  end

  def test_a_script_a_test_names_in_pieces_is_searched_too
    a_repository

    assert_equal [
      "test/integration/a_test.rb:3: SCRIPT = File.join(ROOT, \".github\", \"scripts\", \"run.sh\")",
      ".github/scripts/run.sh",
      ".github/scripts/run.sh:1: cat config/app.yml",
].sort,
      (reads.readers(".github/scripts/run.sh") + reads.readers("config/app.yml")).sort
  end

  def test_a_file_the_tests_reach_is_read_itself
    a_repository

    assert_equal ["tasks/helper.rb"], reads.readers("tasks/helper.rb")
  end

  def test_a_path_in_a_comment_or_in_a_file_no_test_reaches_is_not_read
    a_repository

    assert_empty reads.readers("docs/commented.md") + reads.readers("docs/hidden.md") + reads.readers("docs/other.md")
  end

  def test_files_left_apart_are_not_searched
    a_repository

    assert_empty reads(apart: %w[test/integration/a_test.rb]).readers("docs/guide.md")
  end

  # #424: bin/check passed a commit that appended `exit 3` to a script an
  # integration test runs, .github/scripts/ruby-pin.sh, since removed, and
  # that test failed it. .github/scripts/mise-install.sh is such a script.
  def test_the_search_finds_the_reads_that_the_check_once_passed_unrun
    reads = IntegrationReads.new(root: ROOT, apart: APART)
    paths = %w[.github/scripts/mise-install.sh runtime/sources.yml docs/reference/fledge-kdl.md docs/reference/fledge.usage.kdl mise.toml .github/workflows/ruby-spec.yml]

    assert_equal [], paths.select { |path| reads.readers(path).empty? }
  end

  def test_no_integration_test_reads_a_path_the_check_leaves_them_unrun_for
    reads = IntegrationReads.new(root: ROOT, apart: APART)

    FastCheck::UNREAD.each do |path|
      assert_empty reads.readers(path), "an integration test reads #{path}, so FastCheck::UNREAD must not list it"
    end
  end
end
