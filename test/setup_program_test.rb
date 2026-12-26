# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/stand_in_makensis"
require_relative "../tasks/setup_program"
require_relative "../tasks/step_inputs"
require "open3"

# The setup programs that tasks/setup_program.rb has this computer's
# makensis write for CI to compare, with a stand-in for makensis, and the
# files its CI check reads.
class SetupProgramTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def setup
    @dir = File.realpath(Dir.mktmpdir)
    @folder = File.join(@dir, "folder")
    StandInMakensis.nsis.each { |entry| entry.with(path: entry.path.delete_prefix("tools/")).write_into(@folder) }
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # The folder +name+ of setup programs that +computer+ wrote.
  def written(name, computer)
    out = File.join(@dir, name)
    SetupProgram.new(computer:, log: StringIO.new).write(@folder, out)
    out
  end

  def test_each_kind_of_runtimes_setup_program_is_written_by_this_computers_makensis
    computer = Fledge::Platform.find("x86_64-linux")
    StandInMakensis.write(@folder, computer)
    out = written("out", computer)

    { "default" => "bzip2", "optin" => "lzma" }.each do |kind, compressor|
      setup = File.read(File.join(out, "#{kind}-setup.exe"), encoding: "UTF-8")
      assert_match(/\AMZ makensis(\.rb)?\n/, setup)
      assert_includes setup, "SetCompressor /SOLID #{compressor}\n"
      assert_includes setup, "Delete \"$INSTDIR\\app\\漢字 Ünï.txt\"\n"
    end
  end

  def test_windows_takes_nsis_own
    setup = File.read(File.join(written("out", Fledge::Platform.find("x64-mingw-ucrt")), "default-setup.exe"), encoding: "UTF-8")

    assert_match(/\AMZ makensis\.(exe|rb)\n/, setup)
  end

  def test_folders_of_other_bytes_are_named_with_the_files_that_differ
    folders = %w[windows mac linux].map { |name| File.join(@dir, name) }
    folders.each do |folder|
      FileUtils.mkdir_p(folder)
      SetupProgram::COMPRESSORS.each_key { |name| File.write(File.join(folder, name), "MZ") }
    end

    assert_nil(SetupProgram.compare(*folders).then { nil })
    File.write(File.join(folders.last, "optin-setup.exe"), "ZM")
    error = assert_raises(SetupProgram::Mismatch) { SetupProgram.compare(*folders) }
    assert_equal "#{folders.last} holds other bytes than #{folders.first} in optin-setup.exe", error.message
  end

  # ci.yml reuses the pass of a check whose files have not changed, and
  # these are listed by hand (StepInputs::SETUP_PROGRAM), so this holds the
  # list to what the task loads. version.rb is left out: it changes with
  # each release, and no setup program holds it.
  def test_the_check_reads_every_file_of_this_repository_the_task_loads
    out, status = Open3.capture2(RbConfig.ruby, "-e", 'require "./tasks/setup_program"; puts $LOADED_FEATURES', chdir: ROOT)
    assert_predicate status, :success?
    loaded = out.lines(chomp: true).filter_map { |path| path.delete_prefix("#{ROOT}/") if path.start_with?("#{ROOT}/lib/", "#{ROOT}/tasks/") }

    listed = StepInputs::SETUP_PROGRAM.flat_map { |glob| Dir.glob(glob, base: ROOT) }

    assert_empty loaded - listed - ["lib/fledge/version.rb"]
  end
end
