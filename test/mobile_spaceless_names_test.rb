# frozen_string_literal: true

require_relative "test_helper"

# The names with no space in them that a phone's build gives a folder
# (Fledge::MobileExtensions::SpacelessNames). The computer and what
# makes a link are given, so each test runs on every system, with no
# right to make a link.
class MobileSpacelessNamesTest < Minitest::Test
  def setup
    @dir = Fledge::LongPath.of(Dir.mktmpdir)
    @links = {} # : Hash[String, String]
    @root = make("root")
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def test_a_folder_with_no_space_is_its_own_name_and_nothing_is_made
    folder = make("plain")

    open_names { |names| assert_equal [folder, folder], [names.link(folder), names.fresh(folder)] }

    assert_empty Dir.children(@root)
    assert_empty @links
  end

  def test_a_folder_with_a_space_is_named_by_a_link_in_a_private_folder
    folder = make("Android Sdk")

    open_names do |names|
      link = names.link(folder)

      refute_match(/\s/, link)
      assert link.start_with?("#{File.realpath(@root)}/"), link
      assert_equal folder, @links.fetch(link)
      refute_equal link, names.link(make("another one")), "each folder has a link of its own"
    end
  end

  # A compiler's working folder is named by its real path, which a link
  # would give back with the space.
  def test_a_folder_to_build_in_with_a_space_becomes_a_new_folder
    folder = File.join(make("My Apps"), "extensions")

    open_names do |names|
      fresh = names.fresh(folder)

      refute_match(/\s/, fresh)
      assert_empty Dir.children(fresh)
      assert_empty @links
    end
  end

  def test_the_private_folder_is_removed_however_the_build_ends
    assert_raises(Fledge::Error) do
      open_names do |names|
        names.link(make("a b"))
        raise Fledge::Error, "the build failed"
      end
    end

    assert_empty Dir.children(@root)
  end

  def test_the_next_root_is_taken_when_the_first_has_a_space
    spaced = make("my tmp")

    open_names(roots: [spaced, @root]) do |names|
      assert names.link(make("a b")).start_with?("#{File.realpath(@root)}/")
    end
  end

  def test_a_build_with_no_root_without_a_space_is_refused_naming_the_folder_to_move
    folder = make("a b")

    error = assert_raises(Fledge::Error) { open_names(roots: [make("my tmp")]) { |names| names.link(folder) } }

    assert_includes error.message, "Move #{folder} to a folder with no space in its path"
  end

  def test_a_link_that_cannot_be_made_is_refused_naming_the_folder_to_move
    folder = make("a b")
    refused = -> (*) { raise Errno::EPERM }

    error = assert_raises(Fledge::Error) { open_names(linker: refused) { |names| names.link(folder) } }

    assert_includes error.message, "Move #{folder} to a folder with no space in its path"
  end

  def test_a_builds_temporary_folder_is_replaced_only_where_its_path_has_a_space
    plain, spaced = make("plain"), make("my tmp")

    open_names do |names|
      assert_empty names.temporary_environment(plain)
      environment = names.temporary_environment(spaced)

      assert_equal %w[TMPDIR TEMP TMP], environment.keys
      environment.each_value { |folder| refute_match(/\s/, folder) }
    end
  end

  # Windows names are its own to give (setdef/Fledge#605).
  def test_windows_folders_keep_their_names
    folder = make("a b")

    open_names(host: "x64-mingw-ucrt") { |names| assert_equal [folder, folder], [names.link(folder), names.fresh(folder)] }

    assert_empty Dir.children(@root)
  end

  private def open_names(host: "x86_64-linux", roots: [@root], linker: -> (target, link) { @links[link] = target }, &)
    Fledge::MobileExtensions::SpacelessNames.open(host: Fledge::Platform.find(host), roots:, linker:, &)
  end

  private def make(name)
    File.join(@dir, name).tap { |folder| FileUtils.mkdir_p(folder) }
  end
end
