# frozen_string_literal: true

require_relative "test_helper"
require "open3"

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

  # Unless told otherwise, a build's private folder goes in the
  # computer's temporary folder, or in /tmp where that one's path has a
  # space. A computer with no /tmp says it looked there.
  def test_the_computers_temporary_folder_is_the_first_root_and_tmp_the_next
    plain, spaced, folder = make("plain"), make("my tmp"), make("a b")
    link_under = lambda do |temporary|
      with_temporary_folder(temporary) do
        Fledge::MobileExtensions::SpacelessNames.open(host: Fledge::Platform.find("x86_64-linux"), linker: -> (*) {}) { |names| File.dirname(names.link(folder), 2) }
      end
    end

    assert_equal File.realpath(plain), link_under.call(plain)
    if File.directory?("/tmp")
      assert_equal File.realpath("/tmp"), link_under.call(spaced)
    else
      error = assert_raises(Fledge::Error) { link_under.call(spaced) }
      assert_includes error.message, ", /tmp is a folder without one"
    end
  end

  def test_the_next_root_is_taken_when_the_first_has_a_space
    spaced = make("my tmp")

    open_names(roots: [spaced, @root]) do |names|
      assert names.link(make("a b")).start_with?("#{File.realpath(@root)}/")
    end
  end

  # The names are numbered, so that they stay short, in a private folder
  # that says whose it is, under the first root that will do.
  def test_names_are_numbered_from_one_in_a_private_folder_under_the_first_root
    second = make("second")

    open_names(roots: [@root, second]) do |names|
      linked, built = names.link(make("a b")), names.fresh(make("c d"))

      assert_equal %w[1 2], [linked, built].map { |name| File.basename(name) }
      assert_equal [File.realpath(@root)], [File.dirname(linked, 2)]
      assert File.basename(File.dirname(linked)).start_with?("fledge-"), linked
    end
  end

  def test_a_build_with_no_root_without_a_space_is_refused_naming_the_folder_to_move
    folder, spaced = make("a b"), make("my tmp")

    error = assert_raises(Fledge::Error) { open_names(roots: [spaced]) { |names| names.link(folder) } }

    assert_includes error.message, "none of #{spaced} is a folder without one. Move #{folder} to a folder with no space in its path"
  end

  def test_a_link_that_cannot_be_made_is_refused_naming_the_folder_to_move
    folder = make("a b")
    refused = -> (*) { raise Errno::EPERM }

    error = assert_raises(Fledge::Error) { open_names(linker: refused) { |names| names.link(folder) } }

    assert_includes error.message, "Move #{folder} to a folder with no space in its path"
  end

  def test_a_windows_folder_with_a_space_or_a_tilde_gets_a_name_with_neither
    spaced, tilde, plain = make("a b"), make("JANEDO~1"), make("plain")

    open_names(host: "x64-mingw-ucrt") do |names|
      assert_equal plain, names.link(plain)
      [spaced, tilde].each do |folder|
        name = names.link(folder)

        refute_match(/[\s~]/, name)
        assert_equal folder, @links.fetch(name)
      end
    end
  end

  # %ProgramData% is the second root of a Windows computer, after its
  # temporary folder; a folder of the test's own stands in for it.
  def test_windows_takes_the_next_root_where_the_temporary_folders_path_has_a_space
    roots = [make("my tmp"), make("ProgramData")]

    open_names(host: "x64-mingw-ucrt", roots:) do |names|
      assert names.link(make("a b")).start_with?(File.join(roots.last, ""))
    end
  end

  def test_the_private_folder_is_removed_when_the_build_is_interrupted
    assert_raises(Interrupt) do
      open_names do |names|
        names.fresh(make("a b"))
        raise Interrupt
      end
    end

    assert_empty Dir.children(@root)
  end

  # This computer's own private folder: on Windows by the access list
  # icacls prints, which names no group of other users, and elsewhere by
  # its mode.
  def test_only_this_user_can_use_the_private_folder
    Fledge::MobileExtensions::SpacelessNames.open(host: Fledge::Platform.local, roots: [@root], linker: -> (*) {}) do |names|
      folder = File.dirname(names.link(make("a b")))

      if Gem.win_platform?
        listed, status = Open3.capture2e("icacls", folder.tr("/", "\\"))
        assert status.success?, listed
        assert_equal ["(OI)(CI)(F)", "(OI)(CI)(F)"], listed.scan(/:((?:\([A-Z,]+\))+)\s*$/).flatten, listed
        assert_includes listed, "OWNER RIGHTS:"
        assert_includes listed, "NT AUTHORITY\\SYSTEM:"
      else
        assert_equal 0o700, File.stat(folder).mode & 0o777
      end
    end
  end

  def test_a_private_folder_that_cannot_be_locked_is_refused_saying_why
    folder = make("a b")
    refused = -> (root) { raise Errno::EPERM, "a folder in #{root} can't be kept from other users" }

    error = assert_raises(Fledge::Error) { open_names(host: "x64-mingw-ucrt", maker: refused) { |names| names.link(folder) } }

    assert_includes error.message, "can't be kept from other users"
    assert_includes error.message, "Move #{folder} to a folder with no space in its path"
    assert_empty @links
  end

  # With this computer's own links, symbolic or junctions: what a link
  # leads to stays when the build's folder goes, and so does a folder
  # whose link is gone already.
  def test_removing_the_private_folder_never_follows_a_link
    folder = make("Jane Doe")
    kept = File.join(folder, "keep").tap { |file| File.write(file, "kept") }
    link = nil # : String?

    Fledge::MobileExtensions::SpacelessNames.open(host: Fledge::Platform.local, roots: [@root]) do |names|
      link = names.link(folder)
      assert_equal "kept", File.read(File.join(link, "keep"))
    end

    refute_path_exists link.to_s
    assert_equal "kept", File.read(kept)
  end

  def test_a_junction_is_made_by_mklink_from_variables
    asked = [] # : Array[untyped]
    run = -> (env, command) { asked.push(env, command) && ["", Struct.new(:success?).new(true)] }

    Fledge::MobileExtensions::SpacelessNames.junction("C:/a & %b%", "C:/tmp/1", run:)

    assert_equal [{ "FLEDGE_LINK" => "C:\\tmp\\1", "FLEDGE_TARGET" => "C:\\a & %b%" }, 'mklink /J "%FLEDGE_LINK%" "%FLEDGE_TARGET%"'], asked
  end

  def test_a_junction_mklink_cannot_make_raises_with_what_it_printed
    run = -> (*) { ["Access is denied.\n", Struct.new(:success?).new(false)] }

    error = assert_raises(SystemCallError) { Fledge::MobileExtensions::SpacelessNames.junction("C:/a", "C:/b", run:) }

    assert_includes error.message, "Access is denied."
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

  def test_windows_names_the_temporary_and_program_data_folders_as_roots_by_default
    open_names(host: "x64-mingw-ucrt", roots: nil, linker: nil, maker: nil) { |names| assert_equal make("plain"), names.link(make("plain")) }
  end

  private def open_names(host: "x86_64-linux", roots: [@root], linker: -> (target, link) { @links[link] = target },
    maker: -> (root) { Dir.mktmpdir("fledge-", root) }, &
  )
    Fledge::MobileExtensions::SpacelessNames.open(host: Fledge::Platform.find(host), roots:, linker:, maker:, &)
  end

  private def make(name)
    File.join(@dir, name).tap { |folder| FileUtils.mkdir_p(folder) }
  end

  # Yields with Dir.tmpdir naming +folder+.
  private def with_temporary_folder(folder)
    kept = ENV.fetch("TMPDIR", nil)
    ENV["TMPDIR"] = folder
    yield
  ensure
    ENV["TMPDIR"] = kept
  end
end
