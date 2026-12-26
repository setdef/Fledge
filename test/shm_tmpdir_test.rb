# frozen_string_literal: true

require_relative "test_helper"
require "open3"
require "tmpdir"
require "yaml"

# On Linux the legs' integration tests keep their temporary files in
# /dev/shm, so that the processes running at once don't wait on one disk,
# but only when it is mounted without noexec and has room, which GitHub
# does not document for its runners, so .github/scripts/shm-tmpdir.sh asks
# each time and the step leaves TMPDIR on disk, saying so, when /dev/shm
# cannot hold them. Each test runs the
# script, or the step's own commands, with stand-in findmnt, df, and
# bundle first on PATH, and a folder of its own in place of /dev/shm.
class ShmTmpdirTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  SCRIPT = ".github/scripts/shm-tmpdir.sh"
  CI = YAML.load_file(File.join(ROOT, ".github/workflows/ci.yml"), aliases: true)
  TESTS = CI.dig("jobs", "check", "steps").find { |step| step["name"].to_s.start_with?("Run the integration tests") }

  MEMORY = "rw,nosuid,nodev,relatime,size=8165132k,inode64"

  def test_prints_a_new_folder_in_shm_when_it_is_mounted_without_noexec_and_has_room
    with_stand_ins(options: MEMORY, free_kb: 6_000_000) do |shm, env|
      status, out, err = run_script(env)

      assert_equal 0, status
      assert_equal shm, File.dirname(out.chomp)
      assert File.directory?(out.chomp)
      assert_includes err, "the tests' temporary folder is #{out.chomp}"
    end
  end

  def test_refuses_a_mount_with_noexec
    with_stand_ins(options: "#{MEMORY},noexec", free_kb: 6_000_000) do |shm, env|
      status, out, err = run_script(env)

      assert_equal 1, status
      assert_empty out
      assert_includes err, "leaving TMPDIR on disk, since #{shm} is mounted noexec"
      assert_empty Dir.children(shm)
    end
  end

  def test_accepts_an_option_that_only_contains_the_word_noexec
    with_stand_ins(options: "rw,noexec_not,relatime", free_kb: 6_000_000) do |_shm, env|
      status, = run_script(env)

      assert_equal 0, status
    end
  end

  def test_refuses_a_folder_with_less_room_than_the_tests_peak
    with_stand_ins(options: MEMORY, free_kb: 5_242_879) do |shm, env|
      status, out, err = run_script(env)

      assert_equal 1, status
      assert_empty out
      assert_includes err, "since #{shm} has 5242879 KiB free, and the tests need 5242880 KiB"
    end
  end

  def test_takes_exactly_the_room_the_tests_need
    with_stand_ins(options: MEMORY, free_kb: 5_242_880) do |_shm, env|
      status, = run_script(env)

      assert_equal 0, status
    end
  end

  def test_the_room_the_tests_need_can_be_set_for_a_machine_whose_shm_is_smaller
    with_stand_ins(options: MEMORY, free_kb: 1000) do |_shm, env|
      assert_equal 1, run_script(env).first
      assert_equal 0, run_script(env.merge("SHM_NEEDED_KB" => "1000")).first
    end
  end

  def test_refuses_when_findmnt_cannot_say_how_it_is_mounted
    with_stand_ins(options: nil, free_kb: 6_000_000) do |shm, env|
      status, out, err = run_script(env)

      assert_equal 1, status
      assert_empty out
      assert_includes err, "findmnt did not say how #{shm} is mounted"
    end
  end

  def test_refuses_when_df_says_nothing_of_the_room
    with_stand_ins(options: MEMORY, free_kb: nil) do |_shm, env|
      status, out, err = run_script(env)

      assert_equal 1, status
      assert_empty out
      assert_includes err, "df did not say how much room"
    end
  end

  def test_refuses_a_folder_that_does_not_exist
    with_stand_ins(options: MEMORY, free_kb: 6_000_000) do |shm, env|
      status, out, err = run_script(env.merge("SHM_DIR" => File.join(shm, "missing")))

      assert_equal 1, status
      assert_empty out
      assert_includes err, "missing is not a folder"
    end
  end

  def test_the_step_puts_the_tests_temporary_files_in_shm_on_linux_and_removes_them_after
    with_stand_ins(options: MEMORY, free_kb: 6_000_000) do |shm, env|
      status, out, err = run_step("Linux", env)

      assert_equal 0, status, err
      assert_equal shm, File.dirname(out.chomp), "TMPDIR in the tests' process"
      assert_empty Dir.children(shm), "the folder is removed when the step ends"
    end
  end

  def test_the_step_leaves_tmpdir_alone_on_linux_when_shm_has_noexec_and_says_so
    with_stand_ins(options: "#{MEMORY},noexec", free_kb: 6_000_000) do |_shm, env|
      status, out, err = run_step("Linux", env)

      assert_equal 0, status, err
      assert_equal "TMPDIR is the disk's", out.chomp
      assert_includes err, "leaving TMPDIR on disk"
    end
  end

  def test_the_step_does_not_look_at_shm_on_windows_or_macos
    with_stand_ins(options: MEMORY, free_kb: 6_000_000) do |shm, env|
      %w[Windows macOS].each do |system|
        status, out, err = run_step(system, env)

        assert_equal 0, status, err
        assert_equal "TMPDIR is the disk's", out.chomp, system
        assert_empty err, system
        assert_empty Dir.children(shm), system
      end
    end
  end

  # A step-level TMPDIR would be empty on Windows, so the setting stays in the script.
  def test_the_step_sets_no_tmpdir_itself_and_reads_the_legs_system
    refute_includes TESTS.fetch("env"), "TMPDIR"
    assert_equal "${{ matrix.system }}", TESTS.dig("env", "SYSTEM")
    assert_includes TESTS.fetch("run"), SCRIPT
  end

  private def run_script(env)
    out, err, status = Open3.capture3(env, "sh", SCRIPT, chdir: ROOT)
    [status.exitstatus, out, err]
  end

  # Runs the step's own commands, with a bundle that prints the TMPDIR
  # the tests would see.
  private def run_step(system, env)
    out, err, status = Open3.capture3(env.merge("SYSTEM" => system, "PLATFORM" => "x86_64-linux"), "bash", "-e", "-c", TESTS.fetch("run"), chdir: ROOT)
    [status.exitstatus, out, err]
  end

  private def with_stand_ins(options:, free_kb:)
    Dir.mktmpdir do |dir|
      shm = File.join(dir, "shm")
      bin = File.join(dir, "bin")
      Dir.mkdir(shm)
      Dir.mkdir(bin)
      stand_in(bin, "findmnt", options ? "echo '#{options}'" : "exit 1")
      stand_in(bin, "df", free_kb ? "printf 'Filesystem 1024-blocks Used Available Capacity Mounted\\ntmpfs 8000000 0 #{free_kb} 0%% /dev/shm\\n'" : "exit 1")
      stand_in(bin, "bundle", %(if [ "$(dirname "${TMPDIR:-/}")" = "#{shm}" ]; then echo "$TMPDIR"; else echo "TMPDIR is the disk's"; fi))
      # SHM_NEEDED_KB is cleared, so that a run of this suite that sets it
      # for its own sake (to leave TMPDIR on disk) does not set it here.
      yield shm, { "PATH" => [bin, ENV.fetch("PATH")].join(File::PATH_SEPARATOR), "SHM_DIR" => shm, "SHM_NEEDED_KB" => nil, "TMPDIR" => dir }
    end
  end

  private def stand_in(bin, name, body)
    path = File.join(bin, name)
    File.write(path, "#!/bin/sh\n#{body}\n")
    File.chmod(0o755, path)
  end
end
