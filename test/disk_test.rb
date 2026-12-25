# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/git_repos"

# What a build takes of a folder's files where the disk that builds keeps
# neither an executable bit nor a link: what git records of them.
class DiskTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def write(path, content)
    FileUtils.mkdir_p(File.dirname(File.join(@dir, path)))
    File.binwrite(File.join(@dir, path), content)
  end

  # Records +path+ in the index as a symbolic link to +target+, the file
  # on disk holding the target, as git checks one out where it can make
  # no link.
  def record_link(path, target)
    write(path, target)
    blob = FakeRepo.git(@dir, "hash-object", "-w", path).strip
    FakeRepo.git(@dir, "update-index", "--add", "--cacheinfo", "120000,#{blob},#{path}")
  end

  def recorded(paths, folder: @dir)
    Fledge::Disk::FromGit.new.recorded(folder, Fledge::Entry.at(folder, paths)).to_h { |entry| [entry.path, [entry.type, entry.mode, entry.link]] }
  end

  def test_a_disk_that_keeps_both_takes_each_entry_as_it_is
    entries = [Fledge::Entry.file("run", "", mode: 0o755)]

    assert_same entries, Fledge::Disk.new.recorded(@dir, entries)
    assert_predicate Fledge::Disk.new, :keeps_links?
  end

  def test_a_file_is_executable_or_a_link_as_git_records_it
    write("bin/run", "#!/bin/sh\n")
    write("lib/run.rb", "")
    write("untracked", "")
    File.chmod(0o755, File.join(@dir, "untracked"))
    FakeRepo.git(@dir, "init", "--quiet")
    FakeRepo.git(@dir, "add", "bin/run", "lib/run.rb")
    FakeRepo.git(@dir, "update-index", "--chmod=+x", "bin/run")
    record_link("latest", "bin/run")

    found = recorded(%w[bin/run lib/run.rb untracked latest])

    assert_equal [:file, 0o755, ""], found.fetch("bin/run")
    assert_equal [:file, 0o644, ""], found.fetch("lib/run.rb")
    assert_equal [:file, 0o644, ""], found.fetch("untracked")
    assert_equal [:symlink, 0o777, "bin/run"], found.fetch("latest")
    assert_equal [:directory, 0o755, ""], found.fetch("bin")
    refute_predicate Fledge::Disk::FromGit.new, :keeps_links?
  end

  # A gem's folder may be below its repository's top.
  def test_a_folder_below_the_top_of_its_repository_is_read_by_its_own_paths
    write("gems/one/exe/one", "")
    FakeRepo.git(@dir, "init", "--quiet")
    FakeRepo.git(@dir, "add", ".")
    FakeRepo.git(@dir, "update-index", "--chmod=+x", "gems/one/exe/one")

    assert_equal [:file, 0o755, ""], recorded(["exe/one"], folder: File.join(@dir, "gems/one")).fetch("exe/one")
  end

  def test_a_link_the_disk_has_leads_by_slashes
    link = Fledge::Entry.symlink("latest", "bin\\run")

    assert_equal ["bin/run"], Fledge::Disk::FromGit.new.recorded(@dir, [link]).map(&:link)
  end

  def test_a_folder_in_no_repository_has_no_executable_file
    write("run", "")
    File.chmod(0o755, File.join(@dir, "run"))

    assert_equal [:file, 0o644, ""], recorded(["run"]).fetch("run")
  end

  def test_an_index_git_cannot_read_ends_the_build
    write("run", "")
    FakeRepo.git(@dir, "init", "--quiet")
    write(".git/index", "not an index")

    error = assert_raises(Fledge::Error) { recorded(["run"]) }

    assert_includes error.message, "git could not say which files of #{@dir} are executable or links:"
  end

  def without_git
    path = ENV.fetch("PATH")
    ENV["PATH"] = @dir
    yield
  ensure
    ENV["PATH"] = path if path
  end

  def test_a_repository_read_on_a_computer_without_git_says_to_install_it
    write("run", "")
    write(".git/HEAD", "ref: refs/heads/trunk\n")

    error = without_git { assert_raises(Fledge::Error) { recorded(["run"]) } }

    assert_includes error.message, "Install git"
  end

  def test_a_folder_in_no_repository_needs_no_git
    write("run", "")

    assert_equal [:file, 0o644, ""], without_git { recorded(["run"]) }.fetch("run")
  end
end
