# frozen_string_literal: true

require_relative "test_helper"
require "json"
require "open3"
require "fledge/native_build/shell_scripts"

# How a Ruby of a build on a Windows computer starts a shell script by its
# path, once it has loaded Fledge::NativeBuild::ShellScripts, run with this
# process's Ruby, whose CROSS_COMPILING says that the computer is Windows. The scripts have no
# executable bit, so that no system starts one without sh.
class NativeBuildShellScriptsTest < Minitest::Test
  def setup
    @dir = File.realpath(Dir.mktmpdir)
    { "windows" => "x64-mingw-ucrt", "linux" => "x86_64-linux" }.each do |name, platform|
      File.write(File.join(@dir, "#{name}.rb"), "CROSS_COMPILING = '#{platform}'\n")
    end
    File.write(File.join(@dir, "scripts.rb"), Fledge::NativeBuild::ShellScripts::SOURCE)
    script("configure", "#!/bin/sh\necho ran $*\n")
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def script(name, text)
    path = File.join(@dir, name)
    FileUtils.mkdir_p(File.dirname(path))
    File.binwrite(path, text)
  end

  # What +source+ prints as JSON, run in the scripts' folder by a Ruby of
  # +computer+.
  def answer(source, computer: "windows")
    out, err, status = Open3.capture3({ "RUBYOPT" => nil, "RUBYLIB" => nil }, RbConfig.ruby, "-r", File.join(@dir, "#{computer}.rb"), "-r", File.join(@dir, "scripts.rb"), "-rjson", "-ropen3",
      "-e", source, chdir: @dir)
    assert_predicate status, :success?, err
    JSON.parse(out)
  end

  # What +start+, which leaves a script's output in the file "out", printed.
  def printed(start)
    answer("#{start}\nputs JSON.generate(File.read('out').split(/\\r?\\n/))")
  end

  def test_spawn_starts_a_script_by_its_path
    [
      "spawn('./configure', 'a', out: 'out')",
      "spawn('./configure a', out: 'out')",
      "Process.spawn('./configure', 'a', out: 'out')",
      "Kernel.spawn('./configure', 'a', out: 'out')",
].each do |start|
      assert_equal ["ran a"], printed("Process.wait(#{start})"), start
    end
  end

  # mini_portile2 gives spawn its environment and options as hashes.
  def test_spawn_takes_an_environment_and_a_hash_of_options
    assert_equal ["ran a"], printed("Process.wait(spawn(*[{ 'A' => 'b' }, './configure', 'a', { [:out, :err] => ['out', 'a'] }]))")
  end

  def test_system_backticks_and_popen_start_a_script_by_its_path
    found = answer(<<~RUBY)
      system('./configure', 'a', out: 'system')
      system('./configure b', out: 'line')
      puts JSON.generate([File.read('system'), File.read('line'), `./configure c`, IO.popen(['./configure', 'd'], &:read),
        IO.popen('./configure e', &:read), IO.popen({ 'A' => 'b' }, ['./configure', 'f'], 'r', &:read),
        Open3.capture2('./configure', 'g').first].map(&:strip))
    RUBY

    assert_equal ["ran a", "ran b", "ran c", "ran d", "ran e", "ran f", "ran g"], found
  end

  def test_a_script_is_found_from_the_folder_a_command_starts_in
    script("sub/configure", "#!/usr/bin/env bash\necho sub\n")

    assert_equal ["sub"], printed("Process.wait(spawn('./configure', chdir: 'sub', out: File.expand_path('out')))")
    assert_equal ["sub"], printed("Process.wait(spawn(*['./configure', { chdir: 'sub', out: File.expand_path('out') }]))")
    assert_equal "sub\n", answer("puts JSON.generate(IO.popen(['./configure'], chdir: 'sub', &:read).gsub(\"\\r\", ''))")
  end

  def test_a_script_in_a_folder_with_a_space_starts_by_a_path_of_its_own_or_in_a_line
    script("a folder/configure", "#!/bin/sh\necho spaced $*\n")

    found = answer(<<~RUBY)
      puts JSON.generate([IO.popen('./a folder/configure', &:read), IO.popen('"./a folder/configure" a', &:read)].map(&:strip))
    RUBY

    assert_equal ["spaced", "spaced a"], found
  end

  # A script of another program's, and a name that the PATH is searched for,
  # are left to start as they would.
  def test_only_a_shell_script_named_by_its_path_starts_with_sh
    script("Configure", "#!/usr/bin/env perl\n")
    script("showenv", "#!/bin/shadow\n")

    found = answer(<<~RUBY)
      puts JSON.generate(%w[./Configure ./showenv configure ./absent].map { |name| FledgeShellScripts.command([name]) })
    RUBY

    assert_equal [["./Configure"], ["./showenv"], ["configure"], ["./absent"]], found
  end

  def test_a_computer_that_reads_a_scripts_first_line_is_left_as_it_is
    said = answer("puts JSON.generate(defined?(FledgeShellScripts))", computer: "linux")

    assert_nil said
  end
end
