# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/untracked_excludes"
require "open3"

# The environment in which git ignores the files the check before a push
# leaves out (tasks/untracked_excludes.rb), with git itself as its reader.
class UntrackedExcludesTest < Minitest::Test
  # Which of +names+ git ignores in a repository of its own, in the
  # environment that leaves out +paths+.
  def ignored(paths, names)
    Dir.mktmpdir do |root|
      git(root, "init", "-q")
      UntrackedExcludes.environment(root, paths) do |environment|
        out, _status = Open3.capture2(environment, "git", "check-ignore", "-z", "--stdin", chdir: root, stdin_data: names.join("\0"))
        out.split("\0")
      end
    end
  end

  # What git lists as untracked in a repository that holds +files+, run in
  # the environment that leaves out +paths+, with +config+ set in it.
  def untracked(files, paths, config: {})
    Dir.mktmpdir do |root|
      git(root, "init", "-q")
      config.each { |name, value| git(root, "config", name, value) }
      files.each do |path|
        FileUtils.mkdir_p(File.dirname(File.join(root, path)))
        File.write(File.join(root, path), "")
      end
      UntrackedExcludes.environment(root, paths) do |environment|
        git(root, "ls-files", "--others", "--exclude-standard", env: environment).split("\n")
      end
    end
  end

  def git(root, *, env: {})
    out, status = Open3.capture2e(env, "git", *, chdir: root)
    assert status.success?, out
    out
  end

  # A character that a pattern of gitignore reads as more than itself
  # stands for itself. git is asked about the names, not shown files of
  # them, since Windows allows no file "a*".
  def test_git_ignores_each_file_and_folder_named_and_no_other
    left_out = ["dist/", "a*", "b?", "c[1]", "f ", "new.rb"]
    others = ["ab", "bx", "c1", "f", "lib/new.rb"]
    named = ["dist/1.txt", "a*", "b?", "c[1]", "f ", "new.rb"]

    assert_equal named, ignored(left_out, named + others)
  end

  # git on Windows reads a backslash in a name it is asked about as a
  # folder's separator, so the line itself is read.
  def test_a_backslash_in_a_name_is_written_as_itself
    UntrackedExcludes.environment(Dir.pwd, ["d\\e"], env: {}) do |environment|
      assert_includes File.readlines(environment.fetch("GIT_CONFIG_VALUE_0"), chomp: true), "/d\\\\e"
    end
  end

  def test_what_the_persons_own_excludes_file_ignores_stays_ignored
    Dir.mktmpdir do |dir|
      own = File.join(dir, "ignore")
      File.write(own, "*.swp\n")

      assert_empty untracked(%w[x.swp new.rb], %w[new.rb], config: { "core.excludesFile" => own })
    end
  end

  def test_with_nothing_to_leave_out_the_environment_is_as_it_was
    assert_equal({}, UntrackedExcludes.environment(Dir.pwd, []) { it })
  end

  def test_a_setting_already_in_the_environment_stays
    UntrackedExcludes.environment(Dir.pwd, %w[x], env: { "GIT_CONFIG_COUNT" => "2" }) do |environment|
      assert_equal %w[GIT_CONFIG_COUNT GIT_CONFIG_KEY_2 GIT_CONFIG_VALUE_2], environment.keys
      assert_equal "3", environment.fetch("GIT_CONFIG_COUNT")
    end
  end
end
