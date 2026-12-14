# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/mutation"

# Which files of lib/ a run covers (tasks/mutation/scope.rb), in a
# folder of the test's own.
class MutationScopeTest < Minitest::Test
  LIBRARY = %w[
    lib/fledge.rb
    lib/fledge/archive.rb
    lib/fledge/bundle.rb
    lib/fledge/bundle/selection.rb
    lib/fledge/mobile_project/ios_host_spec.rb
    lib/fledge/run_paths.rb
  ].freeze

  def setup
    @dir = Dir.mktmpdir
    (LIBRARY + %w[lib/fledge/notes.txt test/archive_test.rb test/integration/archive_test.rb]).each do |path|
      FileUtils.mkdir_p(File.dirname(File.join(@dir, path)))
      File.write(File.join(@dir, path), "x" * (path.size * 10))
    end
  end

  def teardown = FileUtils.rm_rf(@dir)

  def scope = Mutation::Scope.new(root: @dir)

  def test_a_changed_file_of_lib_is_covered_and_a_file_that_is_no_ruby_or_not_in_lib_is_not
    selection = scope.selection(%w[lib/fledge/archive.rb lib/fledge/notes.txt docs/guide.md Rakefile])

    assert_equal %w[lib/fledge/archive.rb], selection.files
    assert_empty selection.dropped
  end

  def test_a_changed_file_of_lib_that_is_gone_is_dropped
    selection = scope.selection(%w[lib/fledge/removed.rb lib/fledge/archive.rb])

    assert_equal %w[lib/fledge/archive.rb], selection.files
    assert_equal %w[lib/fledge/removed.rb], selection.dropped
  end

  def test_a_changed_unit_test_covers_the_file_it_is_named_for
    assert_equal %w[lib/fledge/archive.rb], scope.selection(%w[test/archive_test.rb]).files
  end

  # A file's own tests are named for it with more words after, as
  # run_paths_macho_test.rb is run_paths.rb's.
  def test_a_test_named_for_a_file_and_more_covers_the_file
    File.write(File.join(@dir, "test/run_paths_macho_test.rb"), "x")

    assert_equal %w[lib/fledge/run_paths.rb], scope.selection(%w[test/run_paths_macho_test.rb]).files
  end

  # A word the name of a file starts with is not the file: archive_test.rb
  # is not the test of a file named arch.rb.
  def test_a_test_whose_name_only_starts_with_a_files_name_is_not_its_own
    File.write(File.join(@dir, "lib/fledge/arch.rb"), "x")

    assert_equal %w[lib/fledge/archive.rb], scope.selection(%w[test/archive_test.rb]).files
  end

  def test_a_nested_file_has_the_test_named_for_its_folder_and_path
    File.write(File.join(@dir, "test/bundle_test.rb"), "x")
    File.write(File.join(@dir, "test/bundle_selection_test.rb"), "x")
    File.write(File.join(@dir, "test/ios_host_spec_test.rb"), "x")

    assert_equal %w[lib/fledge/bundle.rb lib/fledge/bundle/selection.rb], scope.selection(%w[test/bundle_test.rb]).files
    assert_equal %w[lib/fledge/bundle.rb lib/fledge/bundle/selection.rb], scope.selection(%w[test/bundle_selection_test.rb]).files
    assert_equal %w[lib/fledge/mobile_project/ios_host_spec.rb], scope.selection(%w[test/ios_host_spec_test.rb]).files
  end

  def test_an_integration_test_and_a_support_file_cover_nothing
    assert_empty scope.selection(%w[test/integration/archive_test.rb test/support/gems.rb test/test_helper.rb]).files
  end

  def test_a_file_changed_and_owned_is_covered_once_and_the_files_are_sorted
    selection = scope.selection(%w[lib/fledge/run_paths.rb test/archive_test.rb lib/fledge/archive.rb])

    assert_equal %w[lib/fledge/archive.rb lib/fledge/run_paths.rb], selection.files
  end

  def test_the_files_the_selection_names_are_its_files_and_its_dropped
    selection = scope.selection(%w[lib/fledge/removed.rb lib/fledge/archive.rb])

    assert_equal %w[lib/fledge/archive.rb lib/fledge/removed.rb], selection.paths
  end

  def test_files_named_are_selected_as_changed_files_are_without_their_tests
    selection = scope.named(%w[lib/fledge/archive.rb lib/fledge/removed.rb])

    assert_equal %w[lib/fledge/archive.rb], selection.files
    assert_equal %w[lib/fledge/removed.rb], selection.dropped
  end

  def test_a_name_that_is_no_ruby_file_of_lib_is_an_error
    error = assert_raises(Mutation::Error) { scope.named(%w[lib/fledge/archive.rb test/archive_test.rb]) }

    assert_equal "test/archive_test.rb is no Ruby file of lib/", error.message
  end

  def test_all_is_every_ruby_file_of_lib_and_is_the_whole_of_it
    assert_equal LIBRARY.sort, scope.all.files
    assert scope.all.whole
    refute scope.selection(%w[lib/fledge/archive.rb]).whole
    refute scope.shard(1, 2).whole
  end

  def test_a_shard_is_a_part_of_all_of_lib_and_the_shards_are_all_of_it_once
    parts = (1..3).map { |index| scope.shard(index, 3).files }

    assert_equal LIBRARY.sort, parts.flatten.sort
    assert_equal LIBRARY.size, parts.flatten.size
    assert_equal parts.map(&:sort), parts, "each shard lists its files in order"
  end

  def test_the_shards_balance_the_bytes_of_their_files
    sizes = (1..2).map { |index| scope.shard(index, 2).files.sum { |file| File.size(File.join(@dir, file)) } }

    assert_operator (sizes.max - sizes.min), :<, 200
  end

  def test_a_shard_that_is_not_one_of_the_shards_is_an_error
    [[0, 3], [4, 3], [1, 0]].each do |index, count|
      error = assert_raises(Mutation::Error) { scope.shard(index, count) }

      assert_equal "shard #{index} of #{count} is none of the shards: it takes a number from 1 to the number of shards", error.message
    end
  end

  def test_the_files_of_lib_may_be_a_list_given_in_place_of_the_folder
    listed = Mutation::Scope.new(root: File.join(@dir, "nowhere"), library: %w[lib/fledge/b.rb lib/fledge/a.rb docs/guide.md])

    assert_equal %w[lib/fledge/a.rb lib/fledge/b.rb], listed.all.files
    assert_equal %w[lib/fledge/b.rb], listed.selection(%w[lib/fledge/b.rb lib/fledge/c.rb]).files
  end
end
