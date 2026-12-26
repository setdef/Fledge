# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/untracked_excludes"
require "open3"

# The environment in which git ignores the files the check before a push
# leaves out (tasks/untracked_excludes.rb), with git itself as its reader.
class UntrackedExcludesTest < Minitest::Test
  LEFT_OUT = ["dist/", "a*[1].txt", "new.rb"].freeze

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
  # stands for itself.
  def test_git_ignores_each_file_and_folder_named_and_no_other
    files = ["dist/1.txt", "a*[1].txt", "ab1.txt", "new.rb", "lib/new.rb"]

    assert_equal %w[ab1.txt lib/new.rb], untracked(files, LEFT_OUT)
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
